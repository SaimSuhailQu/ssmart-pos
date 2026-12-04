import { register } from 'node:module';

// Preload entry for `npm test` (`node --import`): registers the
// extensionless-`.ts` resolve hook in `tsResolveHooks.mjs` so test
// files can import production modules that use Vite-style relative
// imports. Test-only; the app build is unaffected.
register('./tsResolveHooks.mjs', import.meta.url);
