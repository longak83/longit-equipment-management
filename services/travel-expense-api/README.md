# Longit – Travel Expense API

Python API retained from the Antigravity local application. It is responsible only for:
- Parsing selected invoice files (PDF/XML/ZIP/XLSX/CSV/TSV).
- Generating the original two-sheet Excel workbook.
- Generating the Word payment request document.

Business data stays in Supabase PostgreSQL and Supabase Storage. The API does not write to the database and does not use a service-role key.

## Environment

Set these variables in the hosting provider:

- `SUPABASE_URL`: Longit Supabase project URL.
- `SUPABASE_ANON_KEY`: publishable/anon key (public key, not service role).
- `CORS_ORIGINS`: comma-separated allowed browser origins. Default includes the Longit GitHub Pages origin.
- `MAX_IMPORT_FILE_BYTES`: optional per-file size cap; default 20 MB.
- `MAX_IMPORT_TOTAL_BYTES`: optional request size cap; default 40 MB.
- `MAX_IMPORT_FILES`: optional file-count cap; default 50 files per request.

The API verifies each caller against Supabase Auth and checks that their role is `admin` or `editor`. Data access and writes remain protected by Supabase RLS.

## Deploy with Docker

Build this directory as a Docker application. The container listens on `$PORT` (default 8080).

Health check: `GET /health`.

After deployment, set the HTTPS API base URL in `window.LONGIT_TRAVEL_EXPENSE_API_URL` in the Longit frontend configuration. Do not put any secret in the frontend.

## Supported endpoints

- `POST /api/import/preview` – multipart form with one or more fields named `files`.
- `POST /api/export/excel` – JSON payload in the same shape used by the Antigravity exporter.
- `POST /api/export/word` – JSON payload in the same shape used by the Antigravity exporter.

All three require `Authorization: Bearer <Supabase access token>`.

## Notes

- PDF files are read using their embedded XML or selectable text layer. Scanned image PDFs are flagged for manual entry; this service does not perform OCR. ZIP/XLSX containers are checked for nested archive depth, entry count, path traversal and expanded size before parsing.
- The Word document intentionally preserves the source app's behavior: it contains only the food/meal invoices.
- Keep the API on HTTPS and restrict CORS to the actual Longit origin(s).
