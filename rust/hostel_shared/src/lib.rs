#[cfg(feature = "pdf")]
pub mod bulk_pdf;
#[cfg(feature = "pdf")]
pub mod pdf_layout;

#[cfg(feature = "pdf")]
pub mod pdf {
    pub use crate::bulk_pdf::build_bulk_rent_ledger_pdf;
}

/// Canonical CSV header row for monthly hostel rent ledger exports.
pub const LEDGER_CSV_HEADER: &str = "room_no,bed_no,resident_id,resident_name,month_year,status,amount_due,amount_paid,due_date,payment_method,upi_reference";

/// Single normalized resident rent ledger row formatted for CSV export.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LedgerCsvRow {
    pub room_no: String,
    pub bed_no: String,
    pub resident_id: String,
    pub resident_name: String,
    pub month_year: String,
    pub status: String,
    pub amount_due: String,
    pub amount_paid: String,
    pub due_date: String,
    pub payment_method: String,
    pub upi_reference: String,
}

/// Strips NUL bytes, neutralizes spreadsheet formula injection, and applies RFC 4180 quoting.
pub fn escape_csv_field(value: &str) -> String {
    let sanitized = value.replace('\0', "");
    let is_formula_risk = sanitized
        .chars()
        .next()
        .is_some_and(|c| matches!(c, '=' | '+' | '-' | '@' | '\t' | '\r'))
        || sanitized
            .trim_start()
            .chars()
            .next()
            .is_some_and(|c| matches!(c, '=' | '+' | '-' | '@'));

    let prefixed = if is_formula_risk {
        format!("'{sanitized}")
    } else {
        sanitized
    };

    if prefixed.contains([',', '"', '\n', '\r']) {
        let escaped = prefixed.replace('"', "\"\"");
        format!("\"{escaped}\"")
    } else {
        prefixed
    }
}

/// Formats rent ledger rows as an RFC 4180 CRLF-delimited CSV document with header.
pub fn format_ledger_csv(rows: &[LedgerCsvRow]) -> String {
    let mut out = String::from(LEDGER_CSV_HEADER);
    out.push_str("\r\n");

    for row in rows {
        let cells = [
            row.room_no.as_str(),
            row.bed_no.as_str(),
            row.resident_id.as_str(),
            row.resident_name.as_str(),
            row.month_year.as_str(),
            row.status.as_str(),
            row.amount_due.as_str(),
            row.amount_paid.as_str(),
            row.due_date.as_str(),
            row.payment_method.as_str(),
            row.upi_reference.as_str(),
        ];

        for (idx, cell) in cells.iter().enumerate() {
            if idx > 0 {
                out.push(',');
            }
            out.push_str(&escape_csv_field(cell));
        }
        out.push_str("\r\n");
    }

    out
}
