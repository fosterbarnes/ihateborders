// a terminal waits for this one, and not for the app: windows finds .com before .exe
use std::env;
use std::io::{stderr, stdin, stdout};
use std::os::windows::io::AsRawHandle;
use std::process::{Command, Stdio, exit};

use windows::Win32::Foundation::{HANDLE, HANDLE_FLAG_INHERIT, HANDLE_FLAGS, SetHandleInformation};

fn main() {
    let args: Vec<_> = env::args_os().skip(1).collect();
    let app = env::current_exe().map(|app| app.with_extension("exe"));
    let mut app = Command::new(app.unwrap_or_default());
    app.args(&args);
    // the window stays open, so there is nothing to wait for
    let window = args.is_empty() || args == ["--hidden"];
    if window {
        app.stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        keep_output();
    }
    let Ok(mut app) = app.spawn() else {
        eprintln!("Couldn't start ihateborders.exe");
        exit(1);
    };
    if !window {
        let code = app.wait().ok().and_then(|status| status.code());
        exit(code.unwrap_or(1));
    }
}

// a script that reads the output waits until every process with a handle to it is gone
fn keep_output() {
    for handle in [
        stdin().as_raw_handle(),
        stdout().as_raw_handle(),
        stderr().as_raw_handle(),
    ] {
        let _ =
            unsafe { SetHandleInformation(HANDLE(handle), HANDLE_FLAG_INHERIT.0, HANDLE_FLAGS(0)) };
    }
}
