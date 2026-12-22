/// Escapes PostgreSQL `LIKE`/`ILIKE` escape and wildcard characters (`\`, `%`,
/// `_`) so literal values match safely via `.ilike(...)`.
String escapePostgresIlike(String value) =>
    value.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');
