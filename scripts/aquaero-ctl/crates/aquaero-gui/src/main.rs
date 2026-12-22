//! `aquaero-gui`: a window to view the aquaero's fan settings and edit fan
//! 4's curve.

use std::path::PathBuf;
use std::process::ExitCode;

use clap::Parser;
use eframe::egui;

use aquaero::access::{default_backup_dir, Locator};
use aquaero::editor::backend::{Backend, SystemDevice};
use aquaero::live_feed::device_opener;
use aquaero::select::discover;
use aquaero_gui::model::{Model, Opener};
use aquaero_gui::view::LiveSource;
use aquaero_gui::GuiApp;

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
    let (model, live) = match model(cli) {
        Ok(opened) => opened,
        Err(message) => {
            eprintln!("aquaero-gui: {message}");
            return ExitCode::FAILURE;
        }
    };
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_title("aquaero")
            .with_app_id("aquaero-gui")
            .with_inner_size([820.0, 760.0]),
        ..Default::default()
    };
    match eframe::run_native(
        "aquaero",
        options,
        Box::new(|_| Ok(Box::new(GuiApp::new(model).with_live(live)))),
    ) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("aquaero-gui: cannot open the window: {error}");
            ExitCode::FAILURE
        }
    }
}

fn model(cli: Cli) -> Result<(Model, LiveSource), String> {
    #[cfg(feature = "fake")]
    if let Some(dump) = &cli.fake {
        return fake_model(dump);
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
    let devices = match (&cli.serial, &locator.hidraw) {
        (None, None) => discover(&locator.sysfs_root, &locator.dev_dir)
            .map_err(|error| error.to_string())?
            .iter()
            .map(|node| node.device_label())
            .collect(),
        _ => Vec::new(),
    };
    let chosen = cli.serial;
    let live: LiveSource = {
        let locator = locator.clone();
        let chosen = chosen.clone();
        Box::new(move |serial| {
            device_opener(
                locator.clone(),
                serial.map(str::to_owned).or_else(|| chosen.clone()),
            )
        })
    };
    let opener: Opener = Box::new(move |serial| {
        let serial = serial.map(str::to_owned).or_else(|| chosen.clone());
        Box::new(SystemDevice::new(
            locator.clone(),
            serial,
            backup_dir.clone(),
        )) as Box<dyn Backend>
    });
    Ok((Model::new(devices, opener), live))
}

#[cfg(feature = "fake")]
fn fake_model(dump: &std::path::Path) -> Result<(Model, LiveSource), String> {
    use std::sync::Arc;

    use aquaero::editor::backend::HeldDevice;
    use aquaero::fake::{FakeDevice, ManualClock};
    use aquaero::snapshot::ConfigBytes;

    let bytes =
        std::fs::read(dump).map_err(|error| format!("cannot read {}: {error}", dump.display()))?;
    let config = ConfigBytes::new(bytes).map_err(|error| error.to_string())?;
    let backups = std::env::temp_dir().join(format!("aquaero-gui-fake-{}", std::process::id()));
    std::fs::create_dir_all(&backups)
        .map_err(|error| format!("cannot create {}: {error}", backups.display()))?;
    let label = format!("fake device from {}", dump.display());
    let opener: Opener = Box::new(move |_| {
        let device = FakeDevice::new(config.clone(), Arc::new(ManualClock::new()));
        Box::new(HeldDevice::new(device, label.clone(), backups.clone())) as Box<dyn Backend>
    });
    let live: LiveSource = Box::new(|_| aquaero::live_feed::sample_opener());
    Ok((Model::new(Vec::new(), opener), live))
}
