//! `aquaero-tui`: view the aquaero's fan settings and edit fan 4's curve.

use std::io;
use std::path::PathBuf;
use std::process::ExitCode;
use std::time::Duration;

use clap::Parser;
use ratatui::crossterm::event::{self, Event};
use ratatui::DefaultTerminal;

use aquaero::access::{default_backup_dir, Locator};
use aquaero::editor::backend::Backend;
use aquaero::editor::backend::SystemDevice;
use aquaero::live_feed::{device_opener, LiveFeed, Opener};
use aquaero::select::discover;
use aquaero_tui::app::App;
use aquaero_tui::keys;
use aquaero_tui::picker::{Picked, Picker};
use aquaero_tui::ui;

/// How often the live panel redraws while no key is pressed.
const LIVE_REDRAW: Duration = Duration::from_millis(500);

#[derive(Debug, Parser)]
#[command(version, about)]
struct Cli {
    /// The USB serial of the aquaero to open, when more than one is connected.
    #[arg(long)]
    serial: Option<String>,

    /// Use this hidraw node instead of looking for one.
    #[arg(long)]
    hidraw: Option<PathBuf>,

    /// Lock file shared with aquaero-ctl
    /// (default: $XDG_RUNTIME_DIR/aquaero-ctl.lock, else /run/aquaero-ctl.lock).
    #[arg(long)]
    lock_file: Option<PathBuf>,

    /// Where the backup taken before each write goes
    /// (default: $STATE_DIRECTORY, else $XDG_STATE_HOME/aquaero-ctl/backups).
    #[arg(long)]
    backup_dir: Option<PathBuf>,

    /// Development only: run against an in-memory device holding this
    /// configuration dump (a .bin). Nothing reaches real hardware.
    #[cfg(feature = "fake")]
    #[arg(long, value_name = "DUMP")]
    fake: Option<PathBuf>,

    #[arg(long, hide = true, default_value = "/sys")]
    sysfs_root: PathBuf,
    #[arg(long, hide = true, default_value = "/dev")]
    dev_dir: PathBuf,
}

fn main() -> ExitCode {
    let cli = Cli::parse();
    let mut terminal = ratatui::init();
    let result = run(&mut terminal, cli);
    ratatui::restore();
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("aquaero-tui: {message}");
            ExitCode::FAILURE
        }
    }
}

fn run(terminal: &mut DefaultTerminal, cli: Cli) -> Result<(), String> {
    let Some((mut backend, live_source)) = open_backend(terminal, cli)? else {
        return Ok(());
    };
    let live = LiveFeed::spawn(live_source, || {});
    let mut app = App::load(backend.as_mut()).map_err(|error| error.to_string())?;
    while !app.should_quit() {
        let live_state = live.state();
        terminal
            .draw(|frame| ui::draw(frame, &app, &live_state))
            .map_err(terminal_error)?;
        if app.busy() {
            app.tick(backend.as_mut());
            continue;
        }
        if !event::poll(LIVE_REDRAW).map_err(terminal_error)? {
            continue;
        }
        if let Event::Key(key) = event::read().map_err(terminal_error)? {
            if let Some(action) = keys::action(key) {
                app.update(action, backend.as_mut());
            }
        }
    }
    Ok(())
}

/// The editing backend and where the live readings come from.
type Opened = (Box<dyn Backend>, Opener);

fn open_backend(terminal: &mut DefaultTerminal, cli: Cli) -> Result<Option<Opened>, String> {
    #[cfg(feature = "fake")]
    if let Some(dump) = &cli.fake {
        return fake_backend(dump).map(|backend| Some((backend, fake_live())));
    }
    let backup_dir = cli
        .backup_dir
        .clone()
        .or_else(default_backup_dir)
        .ok_or("no backup directory: pass --backup-dir, or set XDG_STATE_HOME or HOME")?;
    let locator = Locator {
        sysfs_root: cli.sysfs_root,
        dev_dir: cli.dev_dir,
        hidraw: cli.hidraw,
        lock_file: cli.lock_file,
    };
    let serial = match (cli.serial, &locator.hidraw) {
        (Some(serial), _) => Some(serial),
        (None, Some(_)) => None,
        (None, None) => match pick_device(terminal, &locator)? {
            Some(serial) => serial,
            None => return Ok(None),
        },
    };
    let live = device_opener(locator.clone(), serial.clone());
    Ok(Some((
        Box::new(SystemDevice::new(locator, serial, backup_dir)),
        live,
    )))
}

/// The serial to open: `Some(None)` when only one device is connected,
/// `None` when the owner quit the picker.
fn pick_device(
    terminal: &mut DefaultTerminal,
    locator: &Locator,
) -> Result<Option<Option<String>>, String> {
    let nodes = discover(&locator.sysfs_root, &locator.dev_dir).map_err(|e| e.to_string())?;
    let labels: Vec<String> = nodes.iter().map(|node| node.device_label()).collect();
    let mut picker = Picker::new(labels);
    if picker.labels().len() <= 1 {
        return Ok(Some(None));
    }
    loop {
        terminal
            .draw(|frame| ui::draw_picker(frame, &picker))
            .map_err(terminal_error)?;
        if let Event::Key(key) = event::read().map_err(terminal_error)? {
            match keys::action(key).map(|action| picker.update(action)) {
                Some(Picked::Device(label)) => return Ok(Some(Some(label))),
                Some(Picked::Quit) => return Ok(None),
                Some(Picked::Waiting) | None => {}
            }
        }
    }
}

#[cfg(feature = "fake")]
fn fake_backend(dump: &std::path::Path) -> Result<Box<dyn Backend>, String> {
    use std::sync::Arc;

    use aquaero::editor::backend::HeldDevice;
    use aquaero::fake::{FakeDevice, ManualClock};
    use aquaero::snapshot::ConfigBytes;

    let bytes =
        std::fs::read(dump).map_err(|error| format!("cannot read {}: {error}", dump.display()))?;
    let config = ConfigBytes::new(bytes).map_err(|error| error.to_string())?;
    let backups = std::env::temp_dir().join(format!("aquaero-tui-fake-{}", std::process::id()));
    std::fs::create_dir_all(&backups)
        .map_err(|error| format!("cannot create {}: {error}", backups.display()))?;
    let device = FakeDevice::new(config, Arc::new(ManualClock::new()));
    Ok(Box::new(HeldDevice::new(
        device,
        format!("fake device from {}", dump.display()),
        backups,
    )))
}

/// Live readings for the fake: the sample report, sent over and over.
#[cfg(feature = "fake")]
fn fake_live() -> Opener {
    use std::sync::Arc;

    use aquaero::fake::{FakeDevice, ManualClock};
    use aquaero::hid::ReportSource;
    use aquaero::live::{encode, sample_readings};
    use aquaero::snapshot::{ConfigBytes, CONFIG_LEN};

    Box::new(|| {
        let config = ConfigBytes::new(vec![0; CONFIG_LEN]).map_err(|error| error.to_string())?;
        let device = FakeDevice::new(config, Arc::new(ManualClock::new()))
            .with_input_reports(vec![encode(&sample_readings(true))], true);
        Ok(Box::new(device) as Box<dyn ReportSource + Send>)
    })
}

fn terminal_error(error: io::Error) -> String {
    format!("terminal: {error}")
}
