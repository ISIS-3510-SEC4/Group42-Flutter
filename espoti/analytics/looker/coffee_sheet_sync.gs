/**
 * Sprint 4 · BQ contribuciones → Google Sheets → Looker Studio (OPCIONAL).
 *
 * Úsalo SOLO si tu página oficial de Looker Studio se alimenta de Google
 * Sheets (ver 03_COFFEE_BUSINESS_QUESTION/README.md, paso 1). Si usa otro
 * conector (BigQuery, un conector de Firestore), no lo necesitas.
 *
 * Lee de Firestore (REST, con TU cuenta de Google, que debe tener acceso al
 * proyecto moviles-9132d) los resultados que escribe
 * analytics/coffee_contributions.js y los copia a tres hojas:
 *   coffee_summary · coffee_monthly · coffee_daily
 * La copia es "bajo demanda" (menú Espoti → Actualizar) o con un activador
 * de tiempo; no se descargan ni se suben archivos a mano.
 *
 * ESTADO: no probado (no hay acceso a la cuenta ni al Sheet desde aquí).
 *
 * appsscript.json necesita estos scopes:
 *   "oauthScopes": [
 *     "https://www.googleapis.com/auth/spreadsheets.currentonly",
 *     "https://www.googleapis.com/auth/datastore",
 *     "https://www.googleapis.com/auth/script.external_request"
 *   ]
 */
var PROJECT = 'moviles-9132d';
var BASE = 'https://firestore.googleapis.com/v1/projects/' + PROJECT +
    '/databases/(default)/documents/analytics_results/coffee_contributions_ALL';

function onOpen() {
  SpreadsheetApp.getUi().createMenu('Espoti')
      .addItem('Actualizar contribuciones', 'syncCoffee')
      .addToUi();
}

function fetchJson_(url) {
  var res = UrlFetchApp.fetch(url, {
    headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() },
    muteHttpExceptions: true
  });
  if (res.getResponseCode() !== 200) {
    throw new Error('Firestore ' + res.getResponseCode() + ': ' + res.getContentText());
  }
  return JSON.parse(res.getContentText());
}

// Convierte un valor tipado de la API REST de Firestore a JS.
function value_(v) {
  if (v == null) return '';
  if ('integerValue' in v) return Number(v.integerValue);
  if ('doubleValue' in v) return Number(v.doubleValue);
  if ('stringValue' in v) return v.stringValue;
  if ('booleanValue' in v) return v.booleanValue;
  if ('timestampValue' in v) return new Date(v.timestampValue);
  if ('nullValue' in v) return '';
  return JSON.stringify(v);
}

function rows_(collection, keyName) {
  var json = fetchJson_(BASE + '/' + collection + '?pageSize=1000');
  var docs = json.documents || [];
  var cols = [keyName, 'initiated', 'successful', 'failed', 'cancelled', 'totalCop'];
  var out = [cols];
  docs.forEach(function (d) {
    out.push(cols.map(function (c) { return value_(d.fields[c]); }));
  });
  out = [out[0]].concat(out.slice(1).sort(function (a, b) { return a[0] < b[0] ? -1 : 1; }));
  return out;
}

function write_(name, rows) {
  var ss = SpreadsheetApp.getActive();
  var sheet = ss.getSheetByName(name) || ss.insertSheet(name);
  sheet.clearContents();
  if (rows.length) sheet.getRange(1, 1, rows.length, rows[0].length).setValues(rows);
}

function syncCoffee() {
  var summary = fetchJson_(BASE).fields || {};
  var keys = ['views', 'viewers', 'amountSelections', 'initiated', 'successful', 'failed',
    'cancelled', 'pending', 'successRate', 'failedRate', 'cancelledRate', 'pendingRate',
    'viewToInitiateRate', 'totalCop', 'averageCop', 'medianCop', 'contributors',
    'repeatContributors', 'ignoredUnverified', 'updatedAt'];
  write_('coffee_summary', [keys, keys.map(function (k) { return value_(summary[k]); })]);
  write_('coffee_monthly', rows_('monthly', 'month'));
  write_('coffee_daily', rows_('daily', 'day'));
}
