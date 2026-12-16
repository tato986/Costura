pub mod alerts;
pub mod commands;
pub mod dialog;
pub mod model;
pub mod store;
pub mod xlsx;

use std::sync::Mutex;
use store::Store;
use tauri::Manager;

pub struct AppState {
    pub store: Store,
    pub data: model::AppData,
    pub warning: Option<String>,
    pub session_auth: commands::SessionAuthState,
}

fn init_store_for_app(app: &tauri::AppHandle) -> (Store, model::AppData, Option<String>) {
    #[cfg(target_os = "android")]
    {
        if let Ok(app_data_dir) = app.path().app_data_dir() {
            if let Ok(store) = Store::at(app_data_dir) {
                let (data, load_warning) = store.load();
                let warning = load_warning.or_else(|| store.note().map(str::to_string));
                let _ = store.ensure_daily_backup(&data);
                return (store, data, warning);
            }
        }
    }

    #[cfg(not(target_os = "android"))]
    let _ = app;

    match Store::new() {
        Ok(store) => {
            let (data, load_warning) = store.load();
            let warning = load_warning.or_else(|| store.note().map(str::to_string));
            let _ = store.ensure_daily_backup(&data);
            (store, data, warning)
        }
        Err(err) => {
            let fallback = std::env::temp_dir().join("CosturaTaller");
            let store = match Store::at(fallback) {
                Ok(store) => store,
                Err(fatal) => {
                    eprintln!("No se pudo iniciar el almacenamiento: {fatal}");
                    std::process::exit(1);
                }
            };
            (
                store,
                model::AppData::default(),
                Some(format!(
                    "No se pudo usar la carpeta de datos del usuario ({err}). Se usará una carpeta temporal."
                )),
            )
        }
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    #[cfg(not(target_os = "android"))]
    {
        let args: Vec<String> = std::env::args().collect();
        if args.iter().any(|a| a == "--seed-demo") {
            let store = match Store::new() {
                Ok(s) => s,
                Err(err) => {
                    eprintln!("No se pudo iniciar el almacenamiento: {err}");
                    std::process::exit(1);
                }
            };
            let demo = commands::demo_data();
            if let Err(err) = store.save(&demo) {
                eprintln!("No se pudieron guardar los datos de ejemplo: {err}");
                std::process::exit(1);
            }
            println!(
                "Datos de ejemplo guardados en {}",
                store.data_file().display()
            );
            return;
        }
    }

    // WebView2 en Windows guarda su caché junto a los datos de la app.
    #[cfg(target_os = "windows")]
    if let Ok(pre_store) = Store::new() {
        let webview_dir = pre_store.dir().join("webview");
        let _ = std::fs::create_dir_all(&webview_dir);
        if std::env::var_os("WEBVIEW2_USER_DATA_FOLDER").is_none() {
            std::env::set_var("WEBVIEW2_USER_DATA_FOLDER", &webview_dir);
        }
    }

    tauri::Builder::default()
        .setup(|app| {
            let (store, mut data, warning) = init_store_for_app(app.handle());
            let initial_session_auth = commands::resolve_initial_session_auth(&store, &mut data);
            app.manage(Mutex::new(AppState {
                store,
                data,
                warning,
                session_auth: initial_session_auth,
            }));
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            commands::get_session_status,
            commands::authorize_offline_local_session,
            commands::get_state,
            commands::dismiss_warning,
            commands::save_customer,
            commands::delete_customer,
            commands::save_order,
            commands::delete_order,
            commands::set_order_status,
            commands::add_order_note,
            commands::delete_order_note,
            commands::save_reminder,
            commands::toggle_reminder,
            commands::delete_reminder,
            commands::save_supply,
            commands::delete_supply,
            commands::add_supply_stock,
            commands::add_supply_category,
            commands::delete_supply_category,
            commands::save_garment_template,
            commands::delete_garment_template,
            commands::is_desktop_platform,
            commands::save_order_local_image,
            commands::read_order_local_image,
            commands::delete_order_local_image,
            commands::save_settings,
            commands::get_firestore_export_preview,
            commands::get_firestore_materialized_snapshot,
            commands::get_firebase_env_config,
            commands::google_oauth_desktop_login,
            commands::save_firebase_slots,
            commands::save_secure_session_token,
            commands::get_secure_session_token,
            commands::clear_secure_session_token,
            commands::sync_mirror_state,
            commands::export_accounting_xlsx,
            commands::get_operational_alerts,
            commands::set_supply_deplete_mode,
            commands::set_supply_buy_reminder,
            commands::create_backup,
            commands::list_backups,
            commands::restore_backup,
            commands::set_backup_dir,
            commands::choose_folder,
            commands::open_folder,
            commands::reset_all,
            commands::load_demo,
        ])
        .run(tauri::generate_context!())
        .expect("error al iniciar Costura");
}
