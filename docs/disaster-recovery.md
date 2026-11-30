# Disaster Recovery Runbook — SSmart POS

What to do when something breaks badly. Read this BEFORE you need it.
The shop's data lives in three places: the laptop's SQLite file (the
working copy), Firebase Realtime Database (the shared copy), and
Google Drive `appDataFolder` snapshots (the restore copies). Losing
any ONE of them is recoverable. Losing all three is not — so never
let all three be in doubt at the same time.

## 0. The one rule

**Stop, back up what you have, then fix.** Never wipe, reinstall, or
"clean up" before copying the laptop database file. The file is at
`%APPDATA%\ssmart-pos\mart-pos.db` (copy it to a USB stick or email
it to yourself). A deleted app on the phone loses nothing (data is
in the cloud); a deleted database file on the laptop loses the only
copy of anything not yet synced.

## 1. Firebase is down / quota exceeded / "Sync blocked"

1. Keep selling. The laptop works fully offline on its local
   database; the phone keeps its local cache. Nothing is lost while
   you wait.
2. Check the laptop header: if it says "Sync blocked" (auth), the
   Google sign-in lapsed — sign in with Google again (Drive backup
   sign-in) and restart the app. If it says "Offline", it is the
   network or Firebase itself: wait, do not reinstall.
3. When sync returns, the cloud-first sync reconciles. Check the
   sync-health pill: failed writes name their section. Do NOT enter
   the same sale twice "to be safe" — duplicates are worse than a
   delay. Verify with the 90-second cross-device test (a test entry
   on one device appears on the other).
4. If Firebase is down for hours: end the day on the laptop, run a
   Daily Closing, and take a manual Drive backup from the laptop
   (Back up now). The laptop file is the source of truth until the
   cloud returns.

## 2. The laptop dies / database file is corrupt

1. On another computer (or the same one after repair): install the
   latest SSmart POS desktop release, sign in with the SAME Gmail,
   and let it sync from Firebase. The cloud copy rebuilds the shop.
2. If the cloud copy is ALSO wrong or empty: open the Backups
   dialog, pick the newest local backup (the app keeps 30 daily
   backups under `<userData>/backups/`), restore it (the dialog
   takes a safety backup first), then let it sync up.
3. If both are gone: restore from Google Drive. The Drive snapshots
   (newest 30, `appDataFolder`) can be restored from the phone
   (Drive backup screen → Restore from Drive) or, for the laptop,
   download the JSON from Drive on a computer and ask for help
   rebuilding — the snapshot contains every node, including the
   delete markers, so a restore cannot resurrect deleted customers.

## 3. The phone app is gone / SideStore expired / cannot sign in

1. Do NOT panic about data: the phone holds no unique data. Every
   sale, customer, and khata entry lives in Firebase and on the
   laptop.
2. Reinstall via SideStore (or Zeus as fallback). Never delete the
   app to "fix" sign-in — reinstall OVER it; deleting loses the
   local cache and forces a full re-sync (slow, not fatal).
3. If SideStore sign-in fails with 401/ADI errors: stop retrying
   (Apple rate-limits), wait an hour, then use the laptop +
   iloader reinstall path. The shop runs fine on the laptop alone
   meanwhile.

## 4. Bad data got in (wrong name, wrong balance, deleted customer)

1. Do NOT add a second record "to fix it" — that creates the merge
   problem. Fix the existing record's name/balance on the phone.
2. A deleted customer: deletions propagate by tombstone and are
   permanent by design. If the delete was a mistake, recreate the
   customer and re-add the khata entries from the paper record or
   the Drive snapshot (restore the snapshot into TEST MODE first
   to read the old values, then enter them by hand).
3. A wrong balance: check Daily Cash and the khata entry list
   before editing — the balance is computed from entries; editing
   the balance without the entry leaves them disagreeing.
4. If the cloud itself looks corrupted (rows you never made):
   sign out everywhere, change nothing, and ask for help. The
   UID-locked rules (v2.7.0+) mean only the owner's Google account
   can write — check Firebase Console → Authentication for
   unfamiliar users first.

## 5. The Apple Developer decision ($99/year)

Free Apple ID signing expires every 7 days (max 3 apps) and needs
SideStore re-signing; when Apple's sign-in handshake breaks, every
iPhone install stops. A paid Apple Developer account ($99/year)
signs for 365 days and ends the 7-day cycle entirely — it is the
only fix that removes the signing problem rather than working
around it. The shop does not depend on it (the laptop runs alone),
but the phone does. Decision: owner's call; enrol at
developer.apple.com with the same Apple ID used for SideStore.

## 6. Recovery drill (twice a year, quiet hour)

1. Restore a Drive snapshot into the phone's TEST MODE and confirm
   the numbers match the live app.
2. Restore a laptop backup on a second profile and confirm it opens
   with the right totals.
3. Confirm the Drive snapshot list shows a backup from TODAY.
See `docs/RESTORE_DRILL.md` for the step-by-step drill.
