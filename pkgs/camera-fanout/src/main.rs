use std::path::PathBuf;
use std::process::ExitCode;

use camera_fanout::config::{parse_mode, parse_output, validate, Mode, Output};
use camera_fanout::run::run;
use clap::{ArgAction, Parser};
use tracing_subscriber::layer::SubscriberExt;
use tracing_subscriber::util::SubscriberInitExt;

#[derive(Parser)]
#[command(
    about = "Decode a webcam's MJPG frames once and fan YUYV frames out to v4l2loopback devices; `=mjpeg` outputs get the JPEGs undecoded"
)]
struct Cli {
    #[arg(long)]
    device: PathBuf,
    #[arg(long, value_parser = parse_mode)]
    input: Mode,
    #[arg(long, value_parser = parse_output, action = ArgAction::Append, required = true)]
    output: Vec<Output>,
}

fn init_logging() {
    let journald = tracing_journald::layer().ok();
    let stderr = journald
        .is_none()
        .then(|| tracing_subscriber::fmt::layer().with_writer(std::io::stderr));
    tracing_subscriber::registry()
        .with(journald)
        .with(stderr)
        .init();
}

fn main() -> ExitCode {
    let cli = match Cli::try_parse() {
        Ok(cli) => cli,
        Err(error) => {
            let code = if error.use_stderr() { 2 } else { 0 };
            let _ = error.print();
            return ExitCode::from(code);
        }
    };
    init_logging();
    if let Err(error) = validate(&cli.input, &cli.output) {
        tracing::error!(error = %error, "invalid configuration");
        return ExitCode::from(2);
    }
    match run(cli.input, cli.device, cli.output) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            tracing::error!(error = %error, "camera-fanout stopped");
            ExitCode::from(error.exit_code())
        }
    }
}
