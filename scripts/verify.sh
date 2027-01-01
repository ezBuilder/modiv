#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
before=$(git status --porcelain)
mkdir -p .build/verification
run() {
  local name=$1
  shift
  local log=".build/verification/$name.log"
  echo "Running $name"
  if ! "$@" >"$log" 2>&1; then
    echo "$name failed. Inspect $log in the private build directory."
    # Only expose test names, never captured payloads or local paths.
    grep -Eo 'Test Case .-\[[[:alnum:]_. ]+\]. failed|test [[:alnum:]_:]+ \.\.\. FAILED' "$log" || true
    if [[ "$name" == lint || "$name" == release || "$name" == package ]]; then
      # Compiler diagnostics only. Remove absolute source prefixes and limit output.
      sed -nE 's@^.*/([[:alnum:]_-]+\.swift:[0-9]+:[0-9]+: error: .*)@\1@p; /^error: (link|build|emit-module|compile)/p; /^Undefined symbols/p; /^ld: /p' "$log" | cut -c1-200 | sort -u | sed -n '1,20p'
    fi
    return 1
  fi
  grep -E '^(test result:|[[:space:]]*Executed [0-9]+ tests?,|[[:space:]]*Executed [0-9]+ tests? with)' "$log" | tail -3 || true
}
run wasm-target rustup target add wasm32-unknown-unknown
run runtime cargo build --locked --manifest-path rust/Cargo.toml --release -p modiv-runtime
run wasm cargo build --locked --manifest-path rust/Cargo.toml --release --target wasm32-unknown-unknown -p modiv-clipboard
run rust cargo test --locked --manifest-path rust/Cargo.toml --workspace
run fixture swift build --product ModivLifecycleFixture
run lint swift test --filter DesignLintTests
# The legacy hardware and Trash tests must not run on a personal account.
run regression swift test --filter 'HostRecoveryTests|PurgeMeasurementTests|ClipboardRound2Tests|ClipboardRetentionRegressionTests|ClipboardRestoreRegressionTests|ClipboardCipherTests|ConsentAndSpeechPolicyTests|EvidencePresentationTests|ScriptBrokerAuthorizationTests|ModuleUpdateSecurityTests|ModivIdentityTests|VaultAndPurgeTests|AutoUpdateE2ETests|CommunityHubTests|LocalizationTests|PurgeRecoveryTests|PausedScriptRestoreTests|ProcessLeaseTests|ClipboardExclusionTests|ClipboardMonitoringTests|BundleExchangeTests|BentoLayoutTests|MarketplaceAndAITests|DDCBusSessionTests|WasmSandboxTests|ModivMarkTests|ClipboardProcessHandoffTests|RuntimeReloadRegressionTests|BrokerSessionTests|BrokerRoutingGuardrailTests|PrivacyControlLocalizationTests|ServiceBoundaryTests|VoiceSpeechBoundaryTests|OutboundRequestCoordinatorTests|StoreSafetyEvidenceTests|UpdateTrustAndExchangeTests|ClipboardPortableBackupTests|SelfUninstallRecoveryTests|SecurityGateAndPerfTests/testSecurityAssessmentNeverDispatchesLiveBroker|SecurityGateAndPerfTests/testSecurityAuditHardeningInvariants'
run supplemental swift test --filter 'ScrollCaptureTests|ScrollCaptureRealTextTests|SoulverRound19Tests|PDFStudioRound21Tests'
run integration swift test --filter 'CleanerLocalizationRound27Tests|DialogJumpRound24Tests|ErrorLocalizationRound28Tests|ExpanderSnippetTitleRound34Tests|FeedbackLocalizationRound30Tests|LocalizationRound33Tests|NetGuardRound24Tests|PresenterRound25Tests|ReceiptLocalizationRound32Tests|SharedPartsLocalizationRound29Tests|ShelfLocalizationRound27Tests|ShellLocalizationRound26Tests|StatsLocalizationRound27Tests|StoreLocalizationRound27Tests|TagLocalizationRound31Tests|VoiceNoteRound24Tests|WellnessRound25Tests'
if [[ ${MODIV_DISPOSABLE_ACCOUNT:-0} == 1 ]]; then
  run all swift test
fi
run package bash scripts/build.sh
run release swift build -c release -j 4
[[ "$(git status --porcelain)" == "$before" ]] || { echo "Source tree changed during verification"; exit 1; }
