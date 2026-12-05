//! Slint wiring for depot positions kept by hand (#867): "Neuer Depot-Bestand …", the position form
//! and "Kurse übernehmen". The dialog is `ui/manual_depot_dialog.slint`, the buttons sit in the
//! depot bar (`views_ui.rs`). Every vault call runs on a worker thread and is published only while
//! the same vault is still unlocked. No price is fetched – the depot that reports the same ISIN
//! provides it.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use girocrab_core::Vault;
use girocrab_core::manual_depot::ManualPosition;
use slint::{ComponentHandle, SharedString};

use crate::{MainWindow, ManualDepotState, privacy_on, refresh};

type VaultSlot = Arc<Mutex<Option<Arc<Vault>>>>;

fn vault_of(slot: &VaultSlot) -> Option<Arc<Vault>> {
    slot.lock().ok().and_then(|v| v.clone())
}

/// Bumped by every open and by `reset`: a save that finishes after the dialog was reopened must not
/// close or clear the newer draft.
static DIALOG: AtomicU64 = AtomicU64::new(0);

/// The depot the form writes to, and the ISIN the position held before (None = a new one).
#[derive(Clone, Default)]
struct Draft {
    account_id: i64,
    previous_isin: Option<String>,
}

static DRAFT: Mutex<Option<Draft>> = Mutex::new(None);

fn draft() -> Option<Draft> {
    DRAFT.lock().unwrap_or_else(|e| e.into_inner()).clone()
}

/// Clears the dialog; also called when the vault is locked.
pub fn reset(win: &MainWindow) {
    DIALOG.fetch_add(1, Ordering::SeqCst);
    *DRAFT.lock().unwrap_or_else(|e| e.into_inner()) = None;
    let s = win.global::<ManualDepotState>();
    s.set_open(false);
    s.set_busy(false);
    s.set_mode(0);
    s.set_depot_name(SharedString::new());
    s.set_isin(SharedString::new());
    s.set_label(SharedString::new());
    s.set_quantity(SharedString::new());
    s.set_purchase(SharedString::new());
    s.set_price(SharedString::new());
    s.set_status(SharedString::new());
}

/// Private mode covers the fields, as in the offline dialog.
pub fn sync_mask(win: &MainWindow) {
    win.global::<ManualDepotState>().set_mask(privacy_on(win));
}

fn plain_cents(cents: i64) -> String {
    format!("{},{:02}", cents / 100, cents % 100)
}

fn plain_quantity(q: f64) -> String {
    format!("{q:.8}")
        .trim_end_matches('0')
        .trim_end_matches('.')
        .to_string()
}

fn open(win: &MainWindow, mode: i32, draft: Draft, position: Option<&ManualPosition>) {
    reset(win);
    *DRAFT.lock().unwrap_or_else(|e| e.into_inner()) = Some(draft);
    let s = win.global::<ManualDepotState>();
    s.set_mode(mode);
    if let Some(p) = position {
        s.set_isin(SharedString::from(p.isin.clone()));
        s.set_label(SharedString::from(p.name.clone()));
        s.set_quantity(SharedString::from(plain_quantity(p.quantity)));
        s.set_purchase(SharedString::from(
            p.purchase_price_cents.map(plain_cents).unwrap_or_default(),
        ));
        s.set_price(SharedString::from(
            p.price_cents.map(plain_cents).unwrap_or_default(),
        ));
    }
    sync_mask(win);
    s.set_open(true);
}

/// "Neuer Depot-Bestand …"
pub fn open_new_depot(win: &MainWindow) {
    open(win, 0, Draft::default(), None);
}

/// "Position hinzufügen …" (`position` None) or "Position bearbeiten …".
pub fn open_position(win: &MainWindow, account_id: i64, position: Option<ManualPosition>) {
    open(
        win,
        if position.is_some() { 2 } else { 1 },
        Draft {
            account_id,
            previous_isin: position.as_ref().map(|p| p.isin.clone()),
        },
        position.as_ref(),
    );
}

/// "Position löschen …" asks in the same dialog (mode 3).
pub fn open_delete(win: &MainWindow, account_id: i64, isin: String) {
    open(
        win,
        3,
        Draft {
            account_id,
            previous_isin: Some(isin),
        },
        None,
    );
}

pub fn wire(win: &MainWindow, vault: &VaultSlot) {
    // "Anlegen": an empty depot, which is then selected.
    let (weak, slot) = (win.as_weak(), vault.clone());
    win.global::<ManualDepotState>().on_create_depot(move || {
        let (Some(win), Some(v)) = (weak.upgrade(), vault_of(&slot)) else {
            return;
        };
        let name = win
            .global::<ManualDepotState>()
            .get_depot_name()
            .to_string();
        let generation = DIALOG.load(Ordering::SeqCst);
        win.global::<ManualDepotState>().set_busy(true);
        let (weak, slot) = (win.as_weak(), slot.clone());
        std::thread::spawn(move || {
            let result = v.create_manual_depot(name).map_err(|e| e.to_string());
            let _ = weak.upgrade_in_event_loop(move |win| {
                let Some(current) = vault_of(&slot) else {
                    return;
                };
                if !Arc::ptr_eq(&current, &v) || DIALOG.load(Ordering::SeqCst) != generation {
                    return;
                }
                match result {
                    Ok(id) => {
                        reset(&win);
                        refresh(&win, &current, Some(id));
                        win.set_sync_status("Depot-Bestand angelegt.".into());
                    }
                    Err(e) => {
                        let s = win.global::<ManualDepotState>();
                        s.set_busy(false);
                        s.set_status(e.into());
                    }
                }
            });
        });
    });

    // "Speichern": add or change one position.
    let (weak, slot) = (win.as_weak(), vault.clone());
    win.global::<ManualDepotState>().on_save_position(move || {
        let (Some(win), Some(v)) = (weak.upgrade(), vault_of(&slot)) else {
            return;
        };
        let Some(draft) = draft() else { return };
        let s = win.global::<ManualDepotState>();
        let quantity = s
            .get_quantity()
            .to_string()
            .replace(',', ".")
            .parse::<f64>()
            .ok()
            .filter(|q| *q > 0.0);
        let Some(quantity) = quantity else {
            s.set_status("Bitte eine Stückzahl größer als 0 eingeben.".into());
            return;
        };
        let cents = |text: String| -> Option<i64> {
            let t = text.trim();
            if t.is_empty() {
                return Some(0);
            }
            crate::planning::parse_cents(t)
        };
        let bad_amount = "Bitte einen Betrag von 0 oder mehr eingeben.";
        let purchase = match cents(s.get_purchase().to_string()) {
            Some(c) if c >= 0 => c,
            _ => {
                s.set_status(bad_amount.into());
                return;
            }
        };
        let price = match cents(s.get_price().to_string()) {
            Some(c) if c >= 0 => c,
            _ => {
                s.set_status(bad_amount.into());
                return;
            }
        };
        let (isin, name) = (s.get_isin().to_string(), s.get_label().to_string());
        let generation = DIALOG.load(Ordering::SeqCst);
        s.set_busy(true);
        let (weak, slot) = (win.as_weak(), slot.clone());
        std::thread::spawn(move || {
            let result = v
                .save_manual_position(
                    draft.account_id,
                    draft.previous_isin.clone(),
                    isin,
                    name,
                    quantity,
                    (purchase > 0).then_some(purchase),
                    (price > 0).then_some(price),
                )
                .map_err(|e| e.to_string());
            let _ = weak.upgrade_in_event_loop(move |win| {
                let Some(current) = vault_of(&slot) else {
                    return;
                };
                if !Arc::ptr_eq(&current, &v) || DIALOG.load(Ordering::SeqCst) != generation {
                    return;
                }
                match result {
                    Ok(()) => {
                        reset(&win);
                        refresh(&win, &current, Some(draft.account_id));
                        win.set_sync_status("Position gespeichert.".into());
                    }
                    Err(e) => {
                        let s = win.global::<ManualDepotState>();
                        s.set_busy(false);
                        s.set_status(e.into());
                    }
                }
            });
        });
    });

    // "Löschen"
    let (weak, slot) = (win.as_weak(), vault.clone());
    win.global::<ManualDepotState>()
        .on_delete_position(move || {
            let (Some(win), Some(v)) = (weak.upgrade(), vault_of(&slot)) else {
                return;
            };
            let Some(draft) = draft() else { return };
            let Some(isin) = draft.previous_isin.clone() else {
                return;
            };
            let generation = DIALOG.load(Ordering::SeqCst);
            win.global::<ManualDepotState>().set_busy(true);
            let (weak, slot) = (win.as_weak(), slot.clone());
            std::thread::spawn(move || {
                let result = v
                    .delete_manual_position(draft.account_id, isin)
                    .map_err(|e| e.to_string());
                let _ = weak.upgrade_in_event_loop(move |win| {
                    let Some(current) = vault_of(&slot) else {
                        return;
                    };
                    if !Arc::ptr_eq(&current, &v) || DIALOG.load(Ordering::SeqCst) != generation {
                        return;
                    }
                    reset(&win);
                    if let Err(e) = result {
                        let s = win.global::<ManualDepotState>();
                        s.set_busy(false);
                        s.set_status(e.into());
                    } else {
                        refresh(&win, &current, Some(draft.account_id));
                        win.set_sync_status("Position gelöscht.".into());
                    }
                });
            });
        });

    let weak = win.as_weak();
    win.on_manual_depot_close(move || {
        if let Some(win) = weak.upgrade() {
            reset(&win);
            win.invoke_refocus();
        }
    });

    // "Kurse übernehmen": the last price of the connected depots with the same ISIN.
    let (weak, slot) = (win.as_weak(), vault.clone());
    win.on_depot_refresh_prices(move || {
        let (Some(win), Some(v)) = (weak.upgrade(), vault_of(&slot)) else {
            return;
        };
        let (weak, slot) = (win.as_weak(), slot.clone());
        std::thread::spawn(move || {
            let result = v.refresh_manual_prices().map_err(|e| e.to_string());
            let _ = weak.upgrade_in_event_loop(move |win| {
                let Some(current) = vault_of(&slot) else {
                    return;
                };
                if !Arc::ptr_eq(&current, &v) {
                    return;
                }
                match result {
                    Ok(n) => {
                        // The prices changed in the vault: reload the depot rather than redraw the cache.
                        crate::views_ui::apply_view(&win, &current);
                        win.set_sync_status(format!("Kurse übernommen ({n}).").into())
                    }
                    Err(e) => win.set_sync_status(e.into()),
                }
            });
        });
    });
}

#[cfg(test)]
mod tests {
    use girocrab_core::Vault;

    #[test]
    fn a_manual_depot_is_created_and_holds_its_position() {
        let path =
            std::env::temp_dir().join(format!("girocrab-win-manual-{}.sqlite", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let v = Vault::open(path.display().to_string(), vec![8; 32]).unwrap();
        v.seed_demo_data().unwrap();
        let depot = v.create_manual_depot("Depot im Ausland".into()).unwrap();
        v.save_manual_position(
            depot,
            None,
            "IE00BK5BQT80".into(),
            "".into(),
            12.0,
            Some(9610),
            None,
        )
        .unwrap();
        let positions = v.list_manual_positions(depot).unwrap();
        assert_eq!(positions.len(), 1);
        // the demo depot reports this ISIN at 107,00 € per piece
        assert_eq!(positions[0].price_cents, Some(10_700));
        v.delete_manual_position(depot, "IE00BK5BQT80".into())
            .unwrap();
        assert!(v.list_manual_positions(depot).unwrap().is_empty());
        let _ = std::fs::remove_file(&path);
    }
}
