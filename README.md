# iPOS Glassy – modular Flutter structure

## Features scaffolded
- POS billing screen with product selection, cart, GST/discount, payment selection and PDF/print preview.
- Product Master: add, edit and delete products (in-memory repository).
- Bill List: lists submitted bills for the current app session.
- Dashboard: session sales, bill count and product count.
- Separate models, repositories, controllers, screens, theme and reusable glass widgets.

## Run
1. Extract this folder.
2. Run `flutter pub get`.
3. Run `flutter run`.

## Folder structure
`lib/main.dart` app entry; `app/` navigation shell; `core/` theme and reusable widgets; `models/` product/bill models; `repositories/` in-memory data sources; `controllers/` ChangeNotifier controllers; `screens/` POS, product master, bill list and dashboard.

## Important note
This starter uses in-memory repositories, so data resets when the app restarts. Product Master and POS use the same `ProductRepository`, so added/edited/deleted products are reflected in the POS catalogue during the current app session. Database/API persistence can be added later.
