// SSmart POS desktop — Rust/Tauri Phase 1: read-only dashboard.
// Same Firebase backend as Flutter/Electron; no writes, no local DB.
use chrono::{DateTime, NaiveDateTime, TimeZone};
use serde::Serialize;
use serde_json::Value;

const API_KEY: &str = "AIzaSyBBXuvZ1GCj9v-ZfgIFdmxT7fqBck1GJ6c";
const DATABASE_URL: &str = "https://ssmart-c6e43-default-rtdb.firebaseio.com";

#[derive(Serialize, Default)]
struct DayBills {
    total: f64,
    cash: f64,
    online: f64,
    udhaar: f64,
    count: u32,
}

#[derive(Serialize)]
struct DashboardSummary {
    today: DayBills,
    yesterday: DayBills,
}

fn anonymous_token() -> Result<String, String> {
    let url = format!(
        "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key={API_KEY}"
    );
    let resp: Value = ureq::post(&url)
        .send_json(serde_json::json!({"returnSecureToken": true}))
        .map_err(|e| e.to_string())?
        .into_json()
        .map_err(|e| e.to_string())?;
    resp["idToken"]
        .as_str()
        .map(str::to_string)
        .ok_or_else(|| "no idToken".to_string())
}

fn parse_ts(raw: &str) -> Option<DateTime<chrono_tz::Tz>> {
    let pkt = chrono_tz::Asia::Karachi;
    if let Ok(dt) = DateTime::parse_from_rfc3339(raw) {
        return Some(dt.with_timezone(&pkt));
    }
    for fmt in ["%Y-%m-%dT%H:%M:%S%.f", "%Y-%m-%dT%H:%M:%S", "%Y-%m-%d %H:%M:%S"] {
        if let Ok(naive) = NaiveDateTime::parse_from_str(raw, fmt) {
            return pkt.from_local_datetime(&naive).single();
        }
    }
    None
}

fn bills_on(sales: &Value, day: chrono::NaiveDate) -> DayBills {
    let mut out = DayBills::default();
    let Some(map) = sales.as_object() else { return out };
    for sale in map.values() {
        let ts = sale["timestamp"].as_str().unwrap_or("");
        let Some(dt) = parse_ts(ts) else { continue };
        if dt.date_naive() != day {
            continue;
        }
        let total = sale["total"].as_f64().unwrap_or(0.0);
        out.count += 1;
        out.total += total;
        let legs: Vec<(String, f64)> = match sale["payments"].as_array() {
            Some(payments) if !payments.is_empty() => payments
                .iter()
                .map(|p| {
                    (
                        p["method"]
                            .as_str()
                            .or_else(|| p["payment_method"].as_str())
                            .unwrap_or("Cash")
                            .to_string(),
                        p["amount"].as_f64().unwrap_or(0.0),
                    )
                })
                .collect(),
            _ => vec![(
                sale["payment_method"].as_str().unwrap_or("Cash").to_string(),
                total,
            )],
        };
        for (method, amount) in legs {
            let m = method.to_lowercase();
            if m.contains("khata") || m.contains("udhaar") {
                out.udhaar += amount;
            } else if m.contains("cash") {
                out.cash += amount;
            } else {
                out.online += amount;
            }
        }
    }
    out
}

/// Bills today/yesterday (PKT), split cash/online/udhaar.
/// PREVIEW: billed sales only, not the unified day model (Phase 2).
#[tauri::command]
fn dashboard_summary() -> Result<DashboardSummary, String> {
    let token = anonymous_token()?;
    let url = format!("{DATABASE_URL}/sales.json?auth={token}");
    let sales: Value = ureq::get(&url)
        .call()
        .map_err(|e| e.to_string())?
        .into_json()
        .map_err(|e| e.to_string())?;
    let today = chrono::Utc::now()
        .with_timezone(&chrono_tz::Asia::Karachi)
        .date_naive();
    let yesterday = today - chrono::Duration::days(1);
    Ok(DashboardSummary {
        today: bills_on(&sales, today),
        yesterday: bills_on(&sales, yesterday),
    })
}

fn main() {
    tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![dashboard_summary])
        .run(tauri::generate_context!())
        .expect("error while running SS Mart Tauri");
}
