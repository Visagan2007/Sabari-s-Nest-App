use hostel_shared::{format_ledger_csv, LedgerCsvRow};

const MAX_CSV_ROWS: usize = 10_000;
const MAX_CSV_INPUT_BYTES: usize = 16 * 1024 * 1024;

/// Typed rent ledger row input forwarded across the FRB FFI/WASM boundary.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LedgerCsvRowInput {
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

fn validate_and_convert_rows(rows: Vec<LedgerCsvRowInput>) -> Result<Vec<LedgerCsvRow>, String> {
    if rows.len() > MAX_CSV_ROWS {
        return Err(format!(
            "CSV export row count {} exceeds limit of {MAX_CSV_ROWS}.",
            rows.len()
        ));
    }

    let mut total_bytes: usize = 0;
    let mut converted = Vec::with_capacity(rows.len());

    for row in rows {
        let row_bytes = row.room_no.len()
            + row.bed_no.len()
            + row.resident_id.len()
            + row.resident_name.len()
            + row.month_year.len()
            + row.status.len()
            + row.amount_due.len()
            + row.amount_paid.len()
            + row.due_date.len()
            + row.payment_method.len()
            + row.upi_reference.len();
        total_bytes = total_bytes.saturating_add(row_bytes);
        if total_bytes > MAX_CSV_INPUT_BYTES {
            return Err(format!(
                "CSV export input payload exceeds maximum size of {MAX_CSV_INPUT_BYTES} bytes."
            ));
        }

        converted.push(LedgerCsvRow {
            room_no: row.room_no,
            bed_no: row.bed_no,
            resident_id: row.resident_id,
            resident_name: row.resident_name,
            month_year: row.month_year,
            status: row.status,
            amount_due: row.amount_due,
            amount_paid: row.amount_paid,
            due_date: row.due_date,
            payment_method: row.payment_method,
            upi_reference: row.upi_reference,
        });
    }

    Ok(converted)
}

/// Validates and formats rent ledger rows as a formula-safe, RFC 4180 CRLF CSV string.
pub async fn export_rent_ledger_csv(rows: Vec<LedgerCsvRowInput>) -> Result<String, String> {
    let converted = validate_and_convert_rows(rows)?;
    crate::api::run_cpu_task(move || format_ledger_csv(&converted)).await
}
