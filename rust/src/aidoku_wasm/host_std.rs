//! `std` WASM host imports (buffer/descriptor management, dates, print, sleep).

use chrono::{TimeZone, Utc};
use wasmi::{Caller, Linker};

use super::memory;
use super::store::StoredValue;
use super::HostState;

pub(crate) fn link(linker: &mut Linker<HostState>) -> anyhow::Result<()> {
    linker.func_wrap(
        "std",
        "destroy",
        |mut caller: Caller<'_, HostState>, desc: i32| {
            let was_js = matches!(caller.data().store.get(desc), Some(StoredValue::JsContext));
            let was_webview = matches!(
                caller.data().store.get(desc),
                Some(StoredValue::WebviewContext)
            );
            if was_js || was_webview {
                if let Some(js_h) = caller.data().js_handler.clone() {
                    let tokio_handle = caller.data().tokio_handle.clone();
                    let action = if was_webview {
                        super::host_js::AidokuJsAction::WebviewDestroy
                    } else {
                        super::host_js::AidokuJsAction::DestroyContext
                    };
                    let fut = js_h(super::host_js::AidokuJsRequest {
                        context_id: desc,
                        action,
                        script: String::new(),
                        extra: None,
                    });
                    let _ = tokio_handle.block_on(fut);
                }
            }
            caller.data_mut().store.remove(desc);
        },
    )?;

    linker.func_wrap(
        "std",
        "buffer_len",
        |caller: Caller<'_, HostState>, desc: i32| -> i32 {
            caller
                .data()
                .store
                .as_bytes(desc)
                .map(|b| b.len() as i32)
                .unwrap_or(-1)
        },
    )?;

    linker.func_wrap(
        "std",
        "read_buffer",
        |mut caller: Caller<'_, HostState>, desc: i32, buffer: i32, size: i32| -> i32 {
            let bytes = match caller.data().store.as_bytes(desc) {
                Some(b) => b,
                None => return -1,
            };
            if size as usize > bytes.len() {
                return -2;
            }
            let mem = caller.data().memory.unwrap();
            match memory::write_bytes(mem, &mut caller, buffer, &bytes[..size as usize]) {
                Ok(()) => 0,
                Err(_) => -3,
            }
        },
    )?;

    linker.func_wrap("std", "current_date", |_: Caller<'_, HostState>| -> f64 {
        Utc::now().timestamp_millis() as f64 / 1000.0
    })?;

    // aidoku-rs imports this as `fn utc_offset() -> i64`: the user's offset
    // from UTC in seconds. Any other signature fails the import check, and
    // the source using it cannot be instantiated.
    linker.func_wrap("std", "utc_offset", |_: Caller<'_, HostState>| -> i64 {
        chrono::Local::now().offset().local_minus_utc() as i64
    })?;

    linker.func_wrap(
        "std",
        "parse_date",
        |caller: Caller<'_, HostState>,
         sptr: i32,
         slen: i32,
         fptr: i32,
         flen: i32,
         _lptr: i32,
         _llen: i32,
         tzptr: i32,
         tzlen: i32|
         -> f64 {
            let mem = caller.data().memory.unwrap();
            let string = match memory::read_string(mem, &caller, sptr, slen) {
                Ok(s) => s,
                Err(_) => return -5.0,
            };
            let format = match memory::read_string(mem, &caller, fptr, flen) {
                Ok(s) => s,
                Err(_) => return -5.0,
            };
            let timezone = if tzlen > 0 {
                memory::read_string(mem, &caller, tzptr, tzlen).unwrap_or_default()
            } else {
                String::new()
            };
            parse_date_string(&string, &format, &timezone).unwrap_or(-5.0)
        },
    )?;

    linker.func_wrap(
        "std",
        "print",
        |caller: Caller<'_, HostState>, offset: i32, length: i32| {
            if offset >= 0 && length >= 0 {
                if let Some(mem) = caller.data().memory {
                    if let Ok(s) = memory::read_string(mem, &caller, offset, length) {
                        if let Some(handler) = &caller.data().print_handler {
                            handler(s);
                        }
                    }
                }
            }
        },
    )?;

    linker.func_wrap("std", "abort", |_: Caller<'_, HostState>| {})?;

    linker.func_wrap(
        "std",
        "sleep",
        |caller: Caller<'_, HostState>, seconds: i32| {
            let handle = caller.data().tokio_handle.clone();
            handle.block_on(tokio::time::sleep(std::time::Duration::from_secs(
                seconds.max(0) as u64,
            )));
        },
    )?;

    linker.func_wrap(
        "std",
        "send_partial_result",
        |caller: Caller<'_, HostState>, value_ptr: i32| {
            send_partial_result(&caller, value_ptr);
        },
    )?;

    Ok(())
}

/// Parses `string` with a `DateFormatter` pattern into seconds since the
/// epoch. A date without an offset is read in `timezone`: the user's own for
/// `current`, UTC otherwise (named zones are not known here).
fn parse_date_string(string: &str, format: &str, timezone: &str) -> Option<f64> {
    let string = string.trim();
    let pattern = date_format_to_strftime(format);
    if let Ok(dt) = chrono::DateTime::parse_from_str(string, &pattern) {
        return Some(dt.timestamp_millis() as f64 / 1000.0);
    }
    let naive = chrono::NaiveDateTime::parse_from_str(string, &pattern)
        .ok()
        // A pattern without a time of day is midnight, as with DateFormatter.
        .or_else(|| {
            chrono::NaiveDate::parse_from_str(string, &pattern)
                .ok()
                .and_then(|date| date.and_hms_opt(0, 0, 0))
        })
        // A format already in chrono's syntax, which this host used to take.
        .or_else(|| chrono::NaiveDateTime::parse_from_str(string, format).ok());
    if let Some(naive) = naive {
        let millis = if timezone == "current" {
            chrono::Local
                .from_local_datetime(&naive)
                .earliest()?
                .timestamp_millis()
        } else {
            Utc.from_utc_datetime(&naive).timestamp_millis()
        };
        return Some(millis as f64 / 1000.0);
    }
    chrono::DateTime::parse_from_rfc3339(string)
        .ok()
        .map(|dt| dt.timestamp_millis() as f64 / 1000.0)
}

/// Rewrites a pattern written for Swift's `DateFormatter` (Unicode LDML, what
/// aidoku-rs documents for `parse_date`, e.g. `MMM d, yyyy`) in chrono's
/// strftime syntax: there, letters are literal text and the pattern would
/// never match. Fields chrono cannot parse (eras, quarters, zone names) stay
/// literal, so those dates still fail as before.
fn date_format_to_strftime(pattern: &str) -> String {
    let chars: Vec<char> = pattern.chars().collect();
    let mut out = String::new();
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        if c == '\'' {
            // `''` is a quote; otherwise everything up to the closing quote
            // is literal text.
            i += 1;
            if chars.get(i) == Some(&'\'') {
                out.push('\'');
                i += 1;
                continue;
            }
            while i < chars.len() {
                if chars[i] == '\'' {
                    if chars.get(i + 1) == Some(&'\'') {
                        out.push('\'');
                        i += 2;
                        continue;
                    }
                    i += 1;
                    break;
                }
                push_literal(&mut out, chars[i]);
                i += 1;
            }
            continue;
        }
        let mut run = 1;
        while chars.get(i + run) == Some(&c) {
            run += 1;
        }
        let field = match (c, run) {
            ('y' | 'u', 2) => Some("%y"),
            ('y' | 'u', _) => Some("%Y"),
            ('M' | 'L', 1 | 2) => Some("%m"),
            // %B takes the abbreviated name as well.
            ('M' | 'L', _) => Some("%B"),
            ('d', _) => Some("%d"),
            ('D', _) => Some("%j"),
            ('H' | 'k', _) => Some("%H"),
            ('h' | 'K', _) => Some("%I"),
            ('m', _) => Some("%M"),
            ('s', _) => Some("%S"),
            ('S', 1..=3) => Some("%3f"),
            ('S', 4..=6) => Some("%6f"),
            ('S', _) => Some("%9f"),
            ('a', _) => Some("%p"),
            // %A takes the abbreviated name as well.
            ('E', _) => Some("%A"),
            // `+0900`, `+09:00` and `Z`.
            ('Z' | 'X' | 'x', _) => Some("%#z"),
            _ => None,
        };
        match field {
            Some(spec) => out.push_str(spec),
            None => (0..run).for_each(|_| push_literal(&mut out, c)),
        }
        i += run;
    }
    out
}

fn push_literal(out: &mut String, c: char) {
    if c == '%' {
        out.push_str("%%");
    } else {
        out.push(c);
    }
}

fn send_partial_result(caller: &Caller<'_, HostState>, value_ptr: i32) {
    if value_ptr < 0 {
        return;
    }
    let mem = match caller.data().memory {
        Some(m) => m,
        None => return,
    };
    let Ok(length) = memory::read_u32(mem, caller, value_ptr) else {
        return;
    };
    let Ok(data) = memory::read_bytes(mem, caller, value_ptr + 8, length as i32 - 8) else {
        return;
    };
    if let Some(handler) = &caller.data().partial_result_handler {
        handler(data);
    }
}

pub(crate) fn store_bytes(caller: &mut Caller<'_, HostState>, bytes: Vec<u8>) -> i32 {
    caller.data_mut().store.store(StoredValue::Bytes(bytes))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn date_format_patterns_become_strftime() {
        assert_eq!(date_format_to_strftime("yyyy-MM-dd"), "%Y-%m-%d");
        assert_eq!(date_format_to_strftime("MMM d, yyyy"), "%B %d, %Y");
        assert_eq!(
            date_format_to_strftime("yyyy-MM-dd'T'HH:mm:ss.SSSZ"),
            "%Y-%m-%dT%H:%M:%S.%3f%#z"
        );
        assert_eq!(date_format_to_strftime("h 'o''clock' a"), "%I o'clock %p");
        assert_eq!(date_format_to_strftime("d % M"), "%d %% %m");
    }

    #[test]
    fn parses_date_formatter_patterns() {
        assert_eq!(
            parse_date_string("2024-01-05", "yyyy-MM-dd", "UTC"),
            Some(1704412800.0)
        );
        assert_eq!(
            parse_date_string("Jan 5, 2024", "MMM d, yyyy", "UTC"),
            Some(1704412800.0)
        );
        assert_eq!(
            parse_date_string("January 5, 2024", "MMMM d, yyyy", "UTC"),
            Some(1704412800.0)
        );
        assert_eq!(
            parse_date_string("01-05-2024 13:30", "MM-dd-yyyy HH:mm", "UTC"),
            Some(1704412800.0 + 13.5 * 3600.0)
        );
        assert_eq!(
            parse_date_string("Fri, 05 Jan 2024 1:30 PM", "EEE, dd MMM yyyy h:mm a", ""),
            Some(1704412800.0 + 13.5 * 3600.0)
        );
        assert_eq!(
            parse_date_string(
                "2024-01-05T09:00:00+09:00",
                "yyyy-MM-dd'T'HH:mm:ssZZZZZ",
                "UTC"
            ),
            Some(1704412800.0)
        );
        assert_eq!(
            parse_date_string("2024-01-05T00:00:00Z", "yyyy-MM-dd'T'HH:mm:ssX", "UTC"),
            Some(1704412800.0)
        );
    }

    #[test]
    fn keeps_the_old_fallbacks() {
        // A format already in chrono's syntax.
        assert_eq!(
            parse_date_string("2024-01-05 00:00", "%Y-%m-%d %H:%M", "UTC"),
            Some(1704412800.0)
        );
        // RFC 3339 whatever the format.
        assert_eq!(
            parse_date_string("2024-01-05T00:00:00Z", "dd/MM/yyyy", "UTC"),
            Some(1704412800.0)
        );
        assert_eq!(parse_date_string("yesterday", "dd/MM/yyyy", "UTC"), None);
    }

    #[test]
    fn reads_a_date_without_offset_in_the_given_zone() {
        let naive = chrono::NaiveDate::from_ymd_opt(2024, 1, 5)
            .unwrap()
            .and_hms_opt(0, 0, 0)
            .unwrap();
        let local = chrono::Local
            .from_local_datetime(&naive)
            .earliest()
            .unwrap()
            .timestamp() as f64;
        assert_eq!(
            parse_date_string("2024-01-05", "yyyy-MM-dd", "current"),
            Some(local)
        );
    }
}
