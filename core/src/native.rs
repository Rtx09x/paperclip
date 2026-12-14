//! The native application owns the credentials, folders and UI lifetime.
//! Calls may block on network I/O and must run away from the UI thread.
use crate::devices::{Devices, local_address};
use crate::trust::invalid;
use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::{
    ffi::{CStr, CString, c_char},
    io,
    path::Path,
    sync::{Arc, Mutex},
};

static CURRENT: Mutex<Option<Arc<Devices>>> = Mutex::new(None);

// A square 8-bit luminance bitmap including the QR quiet zone. The desktop
// views render at an integer multiple with nearest-neighbor scaling.
fn desktop_invitation(code: String) -> io::Result<Value> {
    let matrix = qrcode::QrCode::new(code.as_bytes()).map_err(|_| invalid())?;
    let side = matrix.width() + 8;
    let mut pixels = vec![255u8; side * side];
    for y in 0..matrix.width() {
        for x in 0..matrix.width() {
            if matrix[(x, y)] == qrcode::Color::Dark {
                pixels[(y + 4) * side + x + 4] = 0;
            }
        }
    }
    Ok(json!({"code":code,"width":side,"qr":STANDARD.encode(pixels)}))
}

fn request(args: Value) -> io::Result<Value> {
    let field = |name: &str| args[name].as_str().ok_or_else(invalid);
    let command = field("action")?;
    let mut active = CURRENT.lock().map_err(|_| invalid())?;
    if command == "stop" {
        if let Some(device) = active.take() {
            device.stop()
        }
        return Ok(json!({}));
    }
    if command == "start" && active.is_none() {
        let key = STANDARD
            .decode(field("key")?)
            .map_err(|_| invalid())?
            .try_into()
            .map_err(|_| invalid())?;
        *active = Some(Devices::start(
            field("name")?.into(),
            local_address()?,
            Path::new(field("storage")?),
            field("inbox")?.into(),
            key,
        )?);
    }
    let node = active
        .clone()
        .ok_or_else(|| io::Error::other("File sharing is off"))?;
    drop(active);
    match command {
        "desktopInvite" => return desktop_invitation(node.invite()?),
        "invite" => return Ok(json!({"code":node.invite()?})),
        "cancelInvite" => node.cancel_invite(),
        "pair" => return Ok(json!({"id":node.pair(field("code")?)?})),
        "cancel" => node.cancel(field("id")?)?,
        "enableFiles" | "disableFiles" => {
            node.receive_files(field("id")?, command == "enableFiles")?
        }
        "forget" => node.forget(field("id")?)?,
        "shareText" => node.share_text(field("id")?, field("text")?)?,
        "takeText" => return Ok(json!({"text":node.take_text(field("id")?,field("token")?)?})),
        "sendDesktop" => {
            let transfer = node.enqueue(field("id")?, Path::new(field("path")?))?;
            node.retry(&transfer)?;
        }
        "retry" => node.retry(field("id")?)?,
        "discard" => node.discard(field("id")?)?,
        "send" => node.send(field("id")?, Path::new(field("path")?))?,
        "start" | "status" => (),
        _ => return Err(invalid()),
    }
    Ok(node.snapshot())
}

/// # Safety
/// Pass a valid NUL-terminated UTF-8 string for the duration of this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn paperclip_request(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| -> io::Result<Value> {
        if input.is_null() {
            return Err(invalid());
        }
        let bytes = unsafe { CStr::from_ptr(input) }.to_bytes();
        request(serde_json::from_slice(bytes)?)
    })
    .unwrap_or_else(|_| Err(io::Error::other("PaperClip could not finish the request")));
    let response = result.unwrap_or_else(|e| json!({"error":e.to_string()}));
    CString::new(response.to_string()).unwrap().into_raw()
}

/// # Safety
/// Only free strings returned by paperclip_request, exactly once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn paperclip_free(result: *mut c_char) {
    if !result.is_null() {
        drop(unsafe { CString::from_raw(result) })
    }
}
