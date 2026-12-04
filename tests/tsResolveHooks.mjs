import { existsSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

/**
 * ESM resolve hook for `node --test` only (registered by
 * `registerTsResolve.mjs`, loaded via the `--import` flag on the `npm
 * test` script). Production code uses Vite-style extensionless
 * relative imports (`from './format'`), which Node's ESM loader
 * cannot resolve; this hook retries a failed relative resolution
 * with `.ts` appended when such a file exists. It only runs after
 * the default resolution already failed, so it can never shadow a
 * resolvable specifier, and it never touches non-relative imports.
 * It changes nothing about the app build — Vite resolves these
 * imports itself.
 */
export async function resolve(specifier, context, nextResolve) {
  try {
    return await nextResolve(specifier, context);
  } catch (error) {
    const isRelative =
      specifier.startsWith('./') || specifier.startsWith('../');
    if (!isRelative || !context.parentURL) throw error;
    const parentPath = fileURLToPath(context.parentURL);
    const candidate = path.resolve(path.dirname(parentPath), specifier) + '.ts';
    if (existsSync(candidate)) {
      return { url: pathToFileURL(candidate).href, shortCircuit: true };
    }
    throw error;
  }
}
