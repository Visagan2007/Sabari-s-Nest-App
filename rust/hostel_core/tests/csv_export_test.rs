use hostel_core::api::csv_export::{export_rent_ledger_csv, LedgerCsvRowInput};

const EXPECTED_HEADER: &str = "room_no,bed_no,resident_id,resident_name,month_year,status,amount_due,amount_paid,due_date,payment_method,upi_reference";

fn sample_row(name: &str, upi_ref: &str) -> LedgerCsvRowInput {
    LedgerCsvRowInput {
        room_no: "101".to_owned(),
        bed_no: "1".to_owned(),
        resident_id: "res-1".to_owned(),
        resident_name: name.to_owned(),
        month_year: "December 2026".to_owned(),
        status: "pending".to_owned(),
        amount_due: "8500.00".to_owned(),
        amount_paid: "0.00".to_owned(),
        due_date: "2026-12-08".to_owned(),
        payment_method: "upi".to_owned(),
        upi_reference: upi_ref.to_owned(),
    }
}

#[tokio::test]
async fn export_rent_ledger_csv_formats_empty_and_formula_safe_rows() {
    let empty_csv = export_rent_ledger_csv(Vec::new())
        .await
        .expect("empty rows should emit header");
    assert_eq!(empty_csv, format!("{EXPECTED_HEADER}\r\n"));

    let csv = export_rent_ledger_csv(vec![sample_row("  =SUM(A1)", "A\0B,C")])
        .await
        .expect("valid rows should format cleanly");
    assert_eq!(
        csv,
        format!(
            "{EXPECTED_HEADER}\r\n\
             101,1,res-1,'  =SUM(A1),December 2026,pending,8500.00,0.00,2026-12-08,upi,\"AB,C\"\r\n"
        )
    );
}

#[tokio::test]
async fn export_rent_ledger_csv_rejects_excessive_rows_and_payload_bytes() {
    let too_many_rows = vec![sample_row("Asha", ""); 10_001];
    let row_err = export_rent_ledger_csv(too_many_rows)
        .await
        .expect_err("over 10,000 rows must be rejected");
    assert!(row_err.contains("10000") || row_err.contains("10_000"));

    let oversized_name = "x".repeat(16 * 1024 * 1024 + 1);
    let byte_err = export_rent_ledger_csv(vec![sample_row(&oversized_name, "")])
        .await
        .expect_err("over 16 MiB payload must be rejected");
    assert!(byte_err.contains("exceeds"));
}
