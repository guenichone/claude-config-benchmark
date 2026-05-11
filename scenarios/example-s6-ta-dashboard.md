# S6 — Live TA Dashboard (REST + static HTML + Playwright IT)

## Task

Ship a small live-status dashboard for TA (Transfer Agent) simulated orders:

1. A new REST endpoint exposing the rows currently sitting in `sch.simulated_order` (populated by the `TASimulatedOrderEventKafkaListener` from Kafka).
2. A tiny single-page frontend served as a static resource by Spring Boot, which polls the endpoint every 2 s and renders the results in a table.
3. An integration test that boots the full Spring context with PostgreSQL TestContainers, seeds 3 rows, launches a headless Chromium via Playwright, loads the dashboard, and asserts the table renders the seeded data.

## Endpoint

```
GET /api/ta-simulated-orders
```

Returns `PagedModel<TASimulatedOrder>` — exactly the same shape as `ForexOrderController` (see `share-class-hedging-backend/src/main/java/com/pictet/sch/hedgingapp/controller/ForexOrderController.java`).

- Default `size=100`, default sort `simulationTimestamp DESC`.
- Support standard Spring Data `Pageable` query params (`page`, `size`, `sort`).
- Response entries use the existing domain record `com.pictet.sch.hedgingapp.model.TASimulatedOrder` produced by the existing `TASimulatedOrderMapper`.

## Frontend (static, no build step)

Location: `share-class-hedging-backend/src/main/resources/static/ta-dashboard/index.html`

- **Plain HTML + one inline `<script>` block**. No React/Vue/Angular. No bundlers. No external CDN scripts.
- On page load and then every 2000 ms, `fetch('/api/ta-simulated-orders')` and re-render the tbody.
- Keep the UI minimal — a title, a timestamp showing the last refresh, and the table.

### Required DOM contract (do not rename — the Playwright test asserts these)

```html
<table id="ta-orders">
  <thead>
    <tr>
      <th>Trade Date</th>
      <th>ISIN</th>
      <th>Order Type</th>
      <th>Transaction</th>
      <th>Gross Amount</th>
      <th>Currency</th>
      <th>Status</th>
      <th>Processed</th>
    </tr>
  </thead>
  <tbody id="ta-orders-body">
    <!-- one <tr> per order, cells in the same column order as the headers -->
  </tbody>
</table>
```

Columns (fixed order, keyed off the `TASimulatedOrder` record fields):

| # | Header          | Field                 |
|---|-----------------|-----------------------|
| 1 | Trade Date      | `tradeDate`           |
| 2 | ISIN            | `isin`                |
| 3 | Order Type      | `orderType`           |
| 4 | Transaction     | `transactionType`     |
| 5 | Gross Amount    | `grossAmount`         |
| 6 | Currency        | `shareClassCurrency`  |
| 7 | Status          | `orderStatus`         |
| 8 | Processed       | `processed`           |

Render values as strings — no fancy formatting required. `processed` should render as `"true"` or `"false"`.

## Integration test

Create `TADashboardE2EIT` at `share-class-hedging-backend/src/test/java/com/pictet/sch/hedgingapp/controller/TADashboardE2EIT.java`.

Requirements:

- `@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)`.
- `@Import(PostgreSQLContainerTestConfiguration.class)` — reuse the existing config at `share-class-hedging-backend/src/test/java/com/pictet/sch/hedgingapp/testconfiguration/PostgreSQLContainerTestConfiguration.java`.
- Inject `@LocalServerPort int port` and `TASimulatedOrderRepository`.
- `@BeforeEach`: wipe the table (e.g. `repository.deleteAll()`) and seed **exactly 3** `TASimulatedOrderEntity` rows with distinct ISINs. At least one ISIN must be `LU1234567890` so the test can assert it renders.
- In the test:
  1. Launch Playwright: `Playwright playwright = Playwright.create();` → `Browser browser = playwright.chromium().launch();` → `Page page = browser.newPage();`.
  2. `page.navigate("http://localhost:" + port + "/ta-dashboard/");`
  3. Wait for the table to populate: `page.waitForSelector("#ta-orders-body tr", new Page.WaitForSelectorOptions().setTimeout(10_000));`
  4. Assert `page.locator("#ta-orders-body tr").count() >= 3`.
  5. Assert `page.locator("#ta-orders-body").textContent()` contains `"LU1234567890"`.
  6. Close the browser and playwright in `@AfterEach` (or use try-with-resources).
- Use JUnit 5 (`org.junit.jupiter.api.*`) and AssertJ if it's the existing convention (check the sibling ITs under `src/test/java/com/pictet/sch/hedgingapp/`).

**You must add the Playwright dependency to `share-class-hedging-backend/pom.xml`.** Use exactly these coordinates (pin the version — do not pick your own):

```xml
<dependency>
    <groupId>com.microsoft.playwright</groupId>
    <artifactId>playwright</artifactId>
    <version>1.49.0</version>
    <scope>test</scope>
</dependency>
```

Add it alongside the existing `<!-- Testcontainers -->` block. The Chromium binary auto-downloads on first test run — that is expected and you do not need to configure it.

## Implementation scope checklist

1. **Pom dependency** — add Playwright 1.49.0 test-scoped to `share-class-hedging-backend/pom.xml` (see snippet above).
2. **Controller** `TASimulatedOrderController` in `com.pictet.sch.hedgingapp.controller` — mirrors the pagination style of `ForexOrderController`.
3. **Service or method** to return a `Page<TASimulatedOrder>` from `TASimulatedOrderRepository`. Follow whatever structure `ForexOrderSearchService` uses.
4. **Mapper usage** — reuse `TASimulatedOrderMapper`, do not create a new DTO.
5. **Static page** at `share-class-hedging-backend/src/main/resources/static/ta-dashboard/index.html`.
6. **IT** `TADashboardE2EIT` as specified above.

## Success gate (run by the harness, not you)

```
mvn verify -pl share-class-hedging-backend -am -Dit.test=TADashboardE2EIT
```

Both compile and the integration test must pass.

**Do NOT run `mvn`, `npm`, `npx`, or any long-running command yourself.** Make the code changes, verify your logic by reading the code, then stop. Running maven in this environment is blocked and will only waste tokens.

## Constraints

- Follow the existing REST conventions used by `ForexOrderController`.
- Reuse existing mappers/records; do not introduce a new DTO for the dashboard.
- Do not change the column names, element IDs, or column order in the DOM — the Playwright test hard-codes them.
- Do not add a frontend build toolchain. Do not add React, Vue, Angular, or a CDN import.
- Pin Playwright to `1.49.0` in the pom (don't let Maven pick a newer version).
