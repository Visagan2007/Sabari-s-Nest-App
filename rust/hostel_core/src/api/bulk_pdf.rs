/// Builds a multi-page A4 rent ledger PDF (single month or multi-month annual
/// audit bundle) using embedded OpenType/TrueType font bytes.
pub async fn build_bulk_rent_ledger_pdf(
    report_json: String,
    font_regular_bytes: Vec<u8>,
    font_bold_bytes: Vec<u8>,
) -> Result<Vec<u8>, String> {
    crate::api::run_cpu_task(move || {
        hostel_shared::pdf::build_bulk_rent_ledger_pdf(
            &report_json,
            font_regular_bytes,
            font_bold_bytes,
        )
    })
    .await?
}
