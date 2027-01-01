# Storage and recovery

## Before upgrading

Quit older copies of Modiv and stop the Core Engine before upgrading. Back up the vault and keep access to the login Keychain. The release app continues to use `~/Library/Application Support/app.ezbuilder.modiv/`, the `modiv.plugin.` Keychain service prefix and the `app.ezbuilder.modiv.core` agent. Copies with the same bundle ID share data. Removing that data affects every such copy.

The vault contains `Modules/`, `Vaults/<module-id>/data`, module caches, `modiv_config.sqlite` and control files. The development app uses `app.ezbuilder.modiv.dev` for its own vault and agent and `app.ezbuilder.modiv.dev.plugin.` for Keychain services. Previous development builds that shared the release vault will see a fresh development vault. The release data stays in place.

NetGuard now stores new startup snapshots in its module vault. A previous `~/Library/Application Support/Modiv/netguard-persistence-snapshot.json` is left in place. Review that file separately when removing older installations. The first authorized scan establishes a new baseline.

## Clipboard history

Clipboard capture starts off. Enabling history converts existing plaintext history and applies the selected retention period. **Older builds cannot read the converted database.** Keep a protected backup of the original for rollback.

Clipboard history uses SQLCipher for SQLite, including its full-text index and WAL. Images and thumbnails use AES-GCM. The installation key is a random Keychain item. Unlock the login Keychain before trying to open history again. Do not delete the item to troubleshoot. Losing it can make local history unreadable. The configuration database, other modules, file names, backups made by macOS and some staging files are outside this encryption scope.

Unpinned entries expire at or after their last capture plus the configured number of 24-hour periods. The default is 30 days. A successful recapture updates the expiry. Pins survive until unpinned. A paused module with an encrypted database can run maintenance without starting capture. Maintenance checks expiry on open, on wake and hourly. Deleting entries cannot guarantee forensic erasure.

Legacy clipboard migration needs space for a private working copy of the vault. Close other instances first. If another writer holds the SQLite database, let that writer finish and reopen history to retry. It verifies the converted database and media before exchanging directories on the same filesystem. If interrupted, keep the migration directory alongside the vault, unlock the Keychain and reopen history to finish verification. If encrypted media is missing or differs from the retained source, cleanup stops. Preserve both copies if verification fails.

## Back up a module and remove it

Disable the Core Engine and wait for it to stop. In the Hub choose Backup & Remove. Select a durable folder such as Documents, outside app storage, temporary folders and Trash, on a volume supporting hard links. Choose a long unique recovery secret and save it separately. Cancellation before confirmation leaves the module in place.

The resulting `.modivbackup` is a password-protected envelope containing a ZIP of the module files, data, cache, settings and restore metadata. Keychain credentials are excluded. Clipboard data is rekeyed for transport. Exported module files and settings may contain sensitive values. A private temporary directory holds the staging files during export. Verify that the file exists at the reported path. A failed cleanup can leave a valid backup or pending work in `PurgeTransactions`. Preserve that directory and restart to replay the journal. A pending removal blocks reinstall and restore for the same ID. Keep a separate backup until you have checked a restore.

### A previous removal conflicts with an installed module

Older builds could reinstall a module before its credential cleanup finished. Modiv now lists the affected IDs at startup and alongside the removal receipt. Those IDs remain blocked. The host can still open other modules. The credentials and the original removal journal are preserved because old and new credentials share a module ID.

Before resolving such a conflict, stop the app and daemon and preserve the vault and its Keychain entries. Inspect the matching `PurgeTransactions/<transaction>/journal.json` locally. It can contain sensitive settings. If the journal is committed and you have verified that the replacement is the installation to keep, archive that entire transaction directory in protected storage outside the app root while the app is stopped. Restart and check the replacement data and credentials. Do not move an uncommitted journal or discard either copy if the installation is uncertain.

## Restore

With the app and daemon stopped, use a fresh installation without existing state for the module. Only restore an archive you trust, since it can include executable module code. Supply the secret at the prompt.

```sh
/Applications/Modiv.app/Contents/MacOS/Modiv --restore-backup "/path/to/module.modivbackup"
```

Reauthorize credentials, review capture and network preferences, then compare data with your original. Avoid replacing a populated vault. Clipboard restore across real Keychains still needs independent verification.

## Whole-app removal

Settings offers a preview of vault size and a distinct confirmed removal. Confirmation requests service shutdown and starts post-exit cleanup. The helper removes caches and vault files before preferences and credentials. Avoid relaunching the app during cleanup. If cleanup stops after the vault was removed, restarting can create a new vault. Check the report under `~/Library/Logs/<bundle-id>/uninstall-report.txt`. Check Login Items, the vault, preferences and Keychain independently if cleanup stops. Remove the remaining app bundle manually. Review macOS Privacy & Security grants separately. Retain exports outside Modiv’s storage folders. This workflow still needs testing on a disposable macOS account.

## Updates and rollback

Self-installation is disabled. The development package contains an ad-hoc updater. A trusted distribution build needs a trusted signing team and validated recovery behavior. The packaging script accepts MODIV_UPDATER_TEAM_ID only for a matching distribution identity. The signed acceptance gate remains closed even with that setting.

The gated path verifies the download, inspects the staged bundle and helpers, requests daemon shutdown and waits for the updater to acquire the daemon lease and journal the transaction. The updater waits for parent exit, exchanges sibling bundles and requires a credential-checked launch acknowledgement. Recovery checks the journal before normal startup. Live signed recovery and data compatibility have not been established.

If an exchange is interrupted, quit the app, stop its daemon and preserve the live bundle, its sibling `.Modiv.app.update-staged.app` and `Modiv.app.update-journal` together. The staged sibling may be the last working copy. Do not delete it or force another install. Preserve the vault and a pre-update backup. Verify the signature, team and version of both bundles independently before choosing a known-good build. Restore a compatible data backup into an isolated root if the older app cannot read migrated state.

The runtime sandbox can leave a macOS container at `~/Library/Containers/<bundle-id>.runtime`. Review it independently after uninstall. The cleanup report does not certify deletion of OS-managed containers or privacy records.
