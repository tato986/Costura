// ─────────────────────────────────────────────────────────────────────────────
// Costura — Reglas de Alertas Operativas (Paridad con TallerCostura_Android)
// ─────────────────────────────────────────────────────────────────────────────

use crate::model::{parse_date, AppData, Order, Supply};
use chrono::NaiveDate;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct OperationalAlert {
    pub id: String,
    pub kind: String,     // "order_due_2d", "supply_continuous_low", "supply_continuous_buy_reminder", "supply_countable_low"
    pub severity: String, // "info", "warn"
    pub entity_id: String,
    pub title: String,
    pub message: String,
    pub remaining_value: Option<f64>,
    pub unit: Option<String>,
    pub can_deplete_without_alert: bool,
    pub can_enable_buy_reminder: bool,
}

pub fn is_continuous_unit(unit: &str) -> bool {
    matches!(
        unit.trim().to_lowercase().as_str(),
        "yarda" | "metro" | "rollo" | "cono"
    )
}

pub fn is_countable_unit(unit: &str) -> bool {
    !is_continuous_unit(unit)
}

/// Evalúa las alertas operativas de entregas (a 2 días) e insumos (continuos y contables).
pub fn evaluate_operational_alerts(data: &AppData, today: NaiveDate) -> Vec<OperationalAlert> {
    let mut alerts = Vec::new();

    for order in &data.orders {
        if let Some(alert) = evaluate_order_due_alert(order, today) {
            alerts.push(alert);
        }
    }

    for supply in &data.supplies {
        if let Some(alert) = evaluate_supply_alert(supply) {
            alerts.push(alert);
        }
    }

    alerts
}

/// Evalúa `dueDate` (`YYYY-MM-DD`) de pedidos no entregados (`status != "entregado"`)
/// para alertar cuando falten exactamente 2 días, sin exponer datos privados del cliente.
pub fn evaluate_order_due_alert(order: &Order, today: NaiveDate) -> Option<OperationalAlert> {
    if order.status == "entregado" {
        return None;
    }
    let due = parse_date(&order.due_date)?;
    let days_left = (due - today).num_days();
    if days_left != 2 {
        return None;
    }

    let piece = if order.piece_name.trim().is_empty() {
        "Prenda sin título"
    } else {
        order.piece_name.trim()
    };

    Some(OperationalAlert {
        id: format!("due2d_{}", order.id),
        kind: "order_due_2d".to_string(),
        severity: "warn".to_string(),
        entity_id: order.id.clone(),
        title: "Entrega próxima (2 días)".to_string(),
        message: format!("El pedido «{piece}» tiene entrega programada en 2 días ({}).", order.due_date),
        remaining_value: Some(2.0),
        unit: Some("días".to_string()),
        can_deplete_without_alert: false,
        can_enable_buy_reminder: false,
    })
}

/// Evalúa alertas de insumos con paridad exacta con TallerCostura_Android:
/// - Unidades continuas (yarda, metro, rollo, cono):
///   * Si se registra inicialmente con 1 unidad (`reference_stock <= 1.0 && stock == 1.0`), NO alerta.
///   * Si contaba con > 1 unidad (`reference_stock > 1.0`) y baja a `<= 1.0`, alerta poca cantidad.
///   * Si se registra o queda con `< 1.0` unidad (`stock < 1.0` y `reference_stock <= 1.0`), ofrece recordatorio de compra.
/// - Unidades contables / por piezas (unidad, par, otro — ej. botones):
///   * Si `deplete_without_alert == true`, silencia por completo (incluso en 0).
///   * Si `stock < 20 %` de `reference_stock`, avisa piezas exactas restantes y permite elegir reponer o hasta agotar.
pub fn evaluate_supply_alert(supply: &Supply) -> Option<OperationalAlert> {
    if supply.deplete_without_alert {
        return None;
    }

    let ref_stock = if supply.reference_stock > 0.0 {
        supply.reference_stock
    } else {
        supply.stock.max(0.0)
    };

    if is_continuous_unit(&supply.unit) {
        // Caso 1: Contaba con > 1 unidad y bajó a <= 1 unidad -> alerta de poca cantidad
        if ref_stock > 1.0 && supply.stock <= 1.0 {
            return Some(OperationalAlert {
                id: format!("sup_cont_low_{}", supply.id),
                kind: "supply_continuous_low".to_string(),
                severity: "warn".to_string(),
                entity_id: supply.id.clone(),
                title: format!("Poca cantidad: {}", supply.name),
                message: format!(
                    "Queda poca cantidad de «{}» ({:.2} {}).",
                    supply.name,
                    supply.stock.max(0.0),
                    supply.unit
                ),
                remaining_value: Some(supply.stock.max(0.0)),
                unit: Some(supply.unit.clone()),
                can_deplete_without_alert: false,
                can_enable_buy_reminder: true,
            });
        }

        // Caso 2: Registrado inicialmente con exactamente 1 unidad -> NO alertar
        if (ref_stock - 1.0).abs() < 1e-9 && (supply.stock - 1.0).abs() < 1e-9 {
            return None;
        }

        // Caso 3: Registrado o agregado con < 1 unidad (ej. 0.5 yardas) -> ofrecer recordatorio de compra
        if supply.stock > 0.0 && supply.stock < 1.0 && ref_stock <= 1.0 {
            return Some(OperationalAlert {
                id: format!("sup_cont_buy_{}", supply.id),
                kind: "supply_continuous_buy_reminder".to_string(),
                severity: "info".to_string(),
                entity_id: supply.id.clone(),
                title: format!("Recordatorio sugerido: {}", supply.name),
                message: format!(
                    "Tienes {:.2} {} de «{}». ¿Deseas activar un recordatorio para comprar más?",
                    supply.stock, supply.unit, supply.name
                ),
                remaining_value: Some(supply.stock),
                unit: Some(supply.unit.clone()),
                can_deplete_without_alert: false,
                can_enable_buy_reminder: true,
            });
        }

        return None;
    }

    // Insumos contables / por piezas (ej. botones)
    if ref_stock > 0.0 && supply.stock < (ref_stock * 0.20) {
        let exact_pieces = supply.stock.max(0.0).round() as i64;
        return Some(OperationalAlert {
            id: format!("sup_cnt_low_{}", supply.id),
            kind: "supply_countable_low".to_string(),
            severity: "warn".to_string(),
            entity_id: supply.id.clone(),
            title: format!("Stock bajo (< 20 %): {}", supply.name),
            message: format!(
                "Quedan exactamente {} {} de «{}» (menos del 20 % del lote). Elige si deseas reponer o usar hasta agotar existencia.",
                exact_pieces, supply.unit, supply.name
            ),
            remaining_value: Some(exact_pieces as f64),
            unit: Some(supply.unit.clone()),
            can_deplete_without_alert: true,
            can_enable_buy_reminder: false,
        });
    }

    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{Customer, Order, Supply};

    fn d(y: i32, m: u32, day: u32) -> NaiveDate {
        NaiveDate::from_ymd_opt(y, m, day).unwrap()
    }

    #[test]
    fn alerta_entrega_a_2_dias_sin_exponer_datos_privados_del_cliente() {
        let mut data = AppData::default();
        data.customers.push(Customer {
            id: "c1".into(),
            full_name: "María Secreta".into(),
            phone: "+503 7777-8888".into(),
            email: "privado@ejemplo.com".into(),
            ..Default::default()
        });
        data.orders.push(Order {
            id: "ord_100".into(),
            customer_id: "c1".into(),
            piece_name: "Vestido de gala".into(),
            status: "en_confeccion".into(),
            due_date: "2026-11-25".into(),
            ..Default::default()
        });
        data.orders.push(Order {
            id: "ord_101".into(),
            customer_id: "c1".into(),
            piece_name: "Camisa entregada".into(),
            status: "entregado".into(),
            due_date: "2026-11-25".into(),
            ..Default::default()
        });
        data.orders.push(Order {
            id: "ord_102".into(),
            customer_id: "c1".into(),
            piece_name: "Pantalón lejano".into(),
            status: "pendiente".into(),
            due_date: "2026-11-28".into(),
            ..Default::default()
        });

        let alerts = evaluate_operational_alerts(&data, d(2026, 11, 23));
        assert_eq!(alerts.len(), 1);
        assert_eq!(alerts[0].kind, "order_due_2d");
        assert_eq!(alerts[0].entity_id, "ord_100");
        assert!(!alerts[0].message.contains("María Secreta"));
        assert!(!alerts[0].message.contains("7777-8888"));
        assert!(!alerts[0].message.contains("privado@ejemplo.com"));
    }

    #[test]
    fn insumo_continuo_inicial_con_1_yarda_no_alerta() {
        let supply = Supply {
            id: "s_cont_1".into(),
            name: "Lino beige".into(),
            category: "tela".into(),
            unit: "yarda".into(),
            stock: 1.0,
            reference_stock: 1.0,
            ..Default::default()
        };
        assert!(evaluate_supply_alert(&supply).is_none());
    }

    #[test]
    fn insumo_continuo_mayor_a_1_que_baja_a_1_o_menos_alerta() {
        let supply = Supply {
            id: "s_cont_low".into(),
            name: "Seda azul".into(),
            category: "tela".into(),
            unit: "yarda".into(),
            stock: 1.0,
            reference_stock: 5.0,
            ..Default::default()
        };
        let alert = evaluate_supply_alert(&supply).expect("Debe alertar poca cantidad");
        assert_eq!(alert.kind, "supply_continuous_low");
    }

    #[test]
    fn insumo_continuo_menor_a_1_ofrece_recordatorio_de_compra() {
        let supply = Supply {
            id: "s_cont_half".into(),
            name: "Encaje blanco".into(),
            category: "tela".into(),
            unit: "yarda".into(),
            stock: 0.5,
            reference_stock: 0.5,
            ..Default::default()
        };
        let alert = evaluate_supply_alert(&supply).expect("Debe ofrecer recordatorio de compra");
        assert_eq!(alert.kind, "supply_continuous_buy_reminder");
        assert!(alert.can_enable_buy_reminder);
    }

    #[test]
    fn insumo_contable_bajo_20_por_ciento_avisa_piezas_y_respeta_hasta_agotar() {
        let mut botones = Supply {
            id: "s_btn".into(),
            name: "Botones nácar".into(),
            category: "boton".into(),
            unit: "unidad".into(),
            stock: 19.0,
            reference_stock: 100.0,
            deplete_without_alert: false,
            ..Default::default()
        };
        let alert = evaluate_supply_alert(&botones).expect("Debe alertar < 20%");
        assert_eq!(alert.kind, "supply_countable_low");
        assert!(alert.can_deplete_without_alert);
        assert!(alert.message.contains("19"));

        // Al elegir "hasta agotar existencia", silencia incluso al llegar a 0
        botones.deplete_without_alert = true;
        assert!(evaluate_supply_alert(&botones).is_none());
        botones.stock = 0.0;
        assert!(evaluate_supply_alert(&botones).is_none());
    }
}
