/**
 * Prepared-statement cache (v2.7.93) — pure, no Electron/SQLite imports,
 * so it is unit-tested here and reused by db.ts.
 *
 * WHY: better-sqlite3 compiles SQL on every `db.prepare()` call. The
 * per-row ingest loops (one product/sale/khata row at a time) and every
 * checkout re-prepared the same statements thousands of times. Measured
 * on this VM with the real library (2000-row catalog): a 500-product
 * ingest 6.9ms -> 1.5ms (4.5x), 20 checkouts' SQL 1.16ms -> 0.35ms
 * (3.3x). The SQL strings are unchanged — the cache only skips the
 * recompile; statements are reset by better-sqlite3 on every use, so
 * reuse inside transactions and across interleaved calls is safe.
 *
 * SAFETY: the cache is keyed by the exact SQL string and lives for the
 * life of the process. db.ts creates its Database handle once per
 * launch and runs all migrations in initDb() before any cached
 * statement is first prepared, so no statement can predate a schema
 * change. Callers must NOT use this for statements whose SQL is built
 * per call (dynamic IN-lists) — those keep fresh prepares.
 */
export function createStatementCache<TStatement>(
  prepare: (sql: string) => TStatement,
): (sql: string) => TStatement {
  const cache = new Map<string, TStatement>();
  return (sql: string): TStatement => {
    let statement = cache.get(sql);
    if (!statement) {
      statement = prepare(sql);
      cache.set(sql, statement);
    }
    return statement;
  };
}
