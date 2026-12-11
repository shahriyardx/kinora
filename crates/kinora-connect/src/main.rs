//! `kinora-connect`: the connection server for Kinora's internet sharing.
use kinora_connect::server::{self, Options};
use std::process::ExitCode;

const USAGE: &str = "kinora-connect: introduces Kinora devices to each other over the internet.

Usage: kinora-connect [--listen ADDR] [--data DIR] [--host NAME] [--max N]

  --listen ADDR  UDP address to listen on (default 0.0.0.0:47823)
  --data DIR     where the server's key is kept (default ./kinora-connect-data)
  --host NAME    this server's public name or IP, only to print the exact text to paste
  --max N        connections in all (default 2000; each takes about 45 KB)";

fn main() -> ExitCode {
    let mut opts = Options {
        listen: ([0, 0, 0, 0], kinora_connect::PORT).into(),
        data: "kinora-connect-data".into(),
        max: 2_000,
    };
    let mut host = None;
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        let mut value = || args.next().ok_or_else(|| format!("{arg} needs a value"));
        let r: Result<(), String> = (|| {
            match arg.as_str() {
                "--listen" => opts.listen = value()?.parse().map_err(|e| format!("--listen: {e}"))?,
                "--data" => opts.data = value()?.into(),
                "--host" => host = Some(value()?),
                "--max" => opts.max = value()?.parse().map_err(|e| format!("--max: {e}"))?,
                "-h" | "--help" => {
                    println!("{USAGE}");
                    std::process::exit(0);
                }
                "-V" | "--version" => {
                    println!("kinora-connect {}", env!("CARGO_PKG_VERSION"));
                    std::process::exit(0);
                }
                _ => return Err(format!("unknown option {arg}\n\n{USAGE}")),
            }
            Ok(())
        })();
        if let Err(e) = r {
            eprintln!("{e}");
            return ExitCode::from(2);
        }
    }
    // One thread: the server only passes small messages, and it keeps memory low.
    let rt = match tokio::runtime::Builder::new_current_thread().enable_all().build() {
        Ok(rt) => rt,
        Err(e) => {
            eprintln!("kinora-connect: {e}");
            return ExitCode::FAILURE;
        }
    };
    rt.block_on(async {
        let running = match server::start(&opts).await {
            Ok(r) => r,
            Err(e) => {
                eprintln!("kinora-connect: could not start on {}: {e}", opts.listen);
                return ExitCode::FAILURE;
            }
        };
        let host = host.unwrap_or_else(|| "<this server's name or IP>".into());
        println!("kinora-connect {} listening on UDP {}", env!("CARGO_PKG_VERSION"), running.addr);
        println!("In Kinora, Settings → Sharing → Connection server, paste:");
        println!("  {host}:{}#{}", running.addr.port(), running.fingerprint);
        running.wait().await;
        ExitCode::SUCCESS
    })
}
