from __future__ import annotations

import os
import re
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = ROOT / ".github" / "workflows" / "python-tests.yml"
FLUTTER_WORKFLOW = ROOT / ".github" / "workflows" / "flutter-tests.yml"
PROFILE_WORKFLOW = ROOT / ".github" / "workflows" / "ios-profile-verification.yml"
IOS_PROJECT = (
    ROOT / "clients" / "flutter_app" / "ios" / "Runner.xcodeproj" / "project.pbxproj"
)
IOS_APP_DELEGATE = (
    ROOT / "clients" / "flutter_app" / "ios" / "Runner" / "AppDelegate.swift"
)
SHARED_SETUP = ROOT / "shared_lib" / "setup.py"
MIGRATION_REQUIREMENTS = ROOT / "requirements-migrations.txt"


def job_block(source: str, job: str) -> str:
    match = re.search(
        rf"(?ms)^  {re.escape(job)}:\n(.*?)(?=^  [a-z][a-z0-9_]*:\n|\Z)", source
    )
    if match is None:
        raise AssertionError(f"missing workflow job: {job}")
    return match.group(1)


class WorkflowContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = WORKFLOW.read_text(encoding="utf-8")
        cls.flutter_source = FLUTTER_WORKFLOW.read_text(encoding="utf-8")

    def test_triggers_concurrency_and_actions_are_fixed(self):
        self.assertRegex(self.source, r"(?m)^  pull_request:$")
        self.assertRegex(self.source, r"(?m)^  push:$")
        self.assertRegex(self.source, r"(?m)^  workflow_dispatch:$")
        self.assertIn("branches:\n      - main", self.source)
        self.assertIn(
            "github.workflow }}-${{ github.event.pull_request.number || github.ref",
            self.source,
        )
        self.assertIn("cancel-in-progress: true", self.source)
        uses = re.findall(r"(?m)^\s*-?\s*uses:\s*([^\s#]+)", self.source)
        self.assertTrue(uses)
        self.assertTrue(
            all(
                action == "./.github/workflows/flutter-tests.yml"
                or re.fullmatch(
                    r"actions/(?:checkout|setup-python)@[0-9a-f]{40}", action
                )
                for action in uses
            )
        )

    def test_classifier_uses_reliable_event_ranges_and_full_fallback(self):
        block = job_block(self.source, "classify")
        self.assertIn("quick_only: ${{ steps.changes.outputs.quick_only }}", block)
        self.assertIn("fetch-depth: 0", block)
        self.assertIn(
            "github.event.pull_request.base.sha || github.event.before", block
        )
        self.assertIn("github.event.pull_request.head.sha || github.sha", block)
        self.assertIn('--git-diff "$BASE_SHA" "$HEAD_SHA"', block)
        self.assertIn('--git-diff "$BASE_SHA" "$HEAD_SHA" --merge-base', block)
        self.assertGreaterEqual(block.count("classify --full"), 2)
        self.assertNotIn("pip install", block)
        self.assertNotIn("services:", block)

    def test_quick_gate_has_no_database_or_application_install(self):
        block = job_block(self.source, "quick")
        self.assertIn("test_ci_*.py", block)
        self.assertIn("git diff --check", block)
        self.assertNotIn("pip install", block)
        self.assertNotIn("postgres", block.lower())
        self.assertNotIn("services:", block)

    def test_quality_job_uses_changed_paths_and_skips_docs_and_quick(self):
        block = job_block(self.source, "quality")
        self.assertIn("needs: classify", block)
        self.assertIn("needs.classify.outputs.docs_only != 'true'", block)
        self.assertIn("needs.classify.outputs.quick_only != 'true'", block)
        self.assertIn("requirements-quality.txt", block)
        self.assertIn("needs.classify.outputs.base_sha", block)
        self.assertIn("needs.classify.outputs.head_sha", block)
        self.assertIn('--git-diff "$BASE_SHA" "$HEAD_SHA"', block)
        self.assertIn("--merge-base", block)
        self.assertIn("tools.repository_quality check", block)
        self.assertNotIn("black --check", block)
        self.assertNotIn("isort --check", block)

    def test_database_job_retains_dual_version_full_contract(self):
        block = job_block(self.source, "portal_data")
        self.assertIn("needs.classify.outputs.full == 'true'", block)
        self.assertIn("needs.classify.outputs.portal_data == 'true'", block)
        self.assertIn("postgres:15.8-alpine", block)
        self.assertIn("postgres:16.4-alpine", block)
        self.assertIn("requirements-migrations.txt", block)
        self.assertIn("shared_lib/setup.py", block)
        self.assertIn(
            "pip install -r requirements-migrations.txt ./shared_lib",
            block,
        )
        self.assertNotIn("black==", block)
        self.assertNotIn("black --check", block)
        self.assertIn("portal_data_phase_c_migration verify", block)
        self.assertIn("portal_data_phase_c_evidence verify", block)
        self.assertIn("portal_data_phase_c_readiness verify", block)
        self.assertIn("unittest discover -s tests/portal_data -v", block)

    def test_portal_integration_installs_mobile_flask_dependency(self):
        requirements = (ROOT / "apps/mobile_api/requirements.txt").read_text(
            encoding="utf-8"
        )
        flask_requirement = re.search(r"(?m)^Flask==[^\s]+$", requirements)
        self.assertIsNotNone(flask_requirement)
        block = job_block(self.source, "portal_data")
        install = block.split("- name: Install portal data test dependencies", 1)[1]
        install = install.split("- name:", 1)[0]
        self.assertIn(flask_requirement.group(0), install)

    def test_identity_link_jobs_install_shared_runtime_dependencies(self):
        web = job_block(self.source, "web_portal")
        portal_data = job_block(self.source, "portal_data")
        shared_setup = SHARED_SETUP.read_text(encoding="utf-8")
        self.assertIn('"cryptography==43.0.3"', shared_setup)
        self.assertIn("pip install ./shared_lib", web)
        self.assertIn("apps/web_portal/requirements.txt", web)
        self.assertIn("shared_lib/setup.py", web)
        self.assertIn(
            "pip install -r requirements-migrations.txt ./shared_lib", portal_data
        )
        self.assertNotIn(
            "cryptography",
            MIGRATION_REQUIREMENTS.read_text(encoding="utf-8").lower(),
        )
        self.assertNotIn("cryptography", job_block(self.source, "quick").lower())

    def test_each_service_job_is_scope_gated(self):
        commands = {
            "web_portal": "apps/web_portal/tests",
            "mobile_api": "apps/mobile_api/tests",
            "game_broadcast": "apps/game_broadcast_service/tests",
            "notify_cron": "apps/notify_cronjob_service/tests",
            "deployment_tools": 'tools/tests -p "test_deploy_*.py"',
            "update_schedule": "functions/update_game_schedule/tests",
            "line_webhook": "functions/line_webhook_handler/tests",
        }
        for job, command in commands.items():
            with self.subTest(job=job):
                block = job_block(self.source, job)
                self.assertIn("needs.classify.outputs.full == 'true'", block)
                self.assertIn(f"needs.classify.outputs.{job} == 'true'", block)
                self.assertIn(command, block)
                self.assertNotIn("services:", block)
        self.assertIn(
            "functions/game_crawl/tests", job_block(self.source, "update_schedule")
        )
        deployment = job_block(self.source, "deployment_tools")
        self.assertIn("tools.tests.test_ios_candidate_inspector", deployment)
        self.assertIn("os: [ubuntu-latest, windows-latest]", deployment)
        self.assertIn("runs-on: ${{ matrix.os }}", deployment)
        self.assertIn("fail-fast: false", deployment)
        self.assertIn("tools/requirements-ios-profile-intake.txt", deployment)
        self.assertIn("tools.tests.test_ios_certificate_preparation", deployment)
        self.assertIn("tools.tests.test_ios_certificate_pair", deployment)
        self.assertIn("tools.tests.test_ios_certificate_packaging", deployment)
        self.assertIn("tools.tests.test_ios_certificate_custody", deployment)
        self.assertIn("tools.tests.test_ios_profile_validation", deployment)
        self.assertIn("tools.tests.test_ios_pkcs12_compatibility", deployment)
        self.assertIn("tools.tests.test_ios_profile_cms_verification", deployment)
        self.assertIn("tools.tests.test_ios_profile_intake", deployment)
        self.assertIn("tools.tests.test_ios_profile_verification_runner", deployment)

    def test_flutter_is_reusable_with_pinned_platform_contracts(self):
        self.assertRegex(self.flutter_source, r"(?m)^  workflow_call:$")
        self.assertNotRegex(self.flutter_source, r"(?m)^  (?:push|pull_request):$")
        self.assertIn('flutter-version: "3.47.0"', self.flutter_source)
        self.assertIn("channel: stable", self.flutter_source)
        self.assertIn("permissions:\n  contents: read", self.flutter_source)
        self.assertIn("flutter pub get", self.flutter_source)
        self.assertIn(
            "dart format --output=none --set-exit-if-changed .",
            self.flutter_source,
        )
        self.assertIn("flutter analyze", self.flutter_source)
        self.assertIn("flutter test", self.flutter_source)
        self.assertIn("--dart-define=APP_FLAVOR=development", self.flutter_source)
        self.assertIn("--dart-define=CLIENT_MODE=fake", self.flutter_source)
        ios = job_block(self.flutter_source, "ios_compile_contract")
        self.assertIn("runs-on: macos-15", ios)
        native = job_block(self.flutter_source, "ios_xcode_feasibility")
        self.assertIn("python -m tools.ios_pkcs12_compatibility", native)
        self.assertIn("python -m tools.ios_profile_cms_rehearsal", native)
        self.assertIn(
            "python -m tools.ios_profile_verification_runner --rehearsal", native
        )
        self.assertIn("tools/requirements-ios-profile-intake.txt", native)
        self.assertIn("flutter build ipa --release --no-codesign", ios)
        self.assertIn("IOS_TESTFLIGHT_CONTRACT_TEST=YES", ios)
        self.assertIn("IOS_EXTERNAL_SIGNING_READY=NO", ios)
        self.assertIn("APPLE_PROVIDER_CONFIGURED_EXTERNALLY=NO", ios)
        self.assertIn("codesign --verify", ios)
        self.assertIn("tw.org.ntubtob.portal", ios)
        self.assertIn("git diff --quiet", ios)
        self.assertIn("git diff --cached --quiet", ios)
        self.assertNotIn("git diff --exit-code", ios)
        self.assertNotIn("git diff --cached --exit-code", ios)
        self.assertIn("git ls-files --others --exclude-standard", ios)
        self.assertIn(
            "grep -Fvx",
            ios,
        )
        self.assertIn(
            "-e 'ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved'",
            ios,
        )
        self.assertIn(
            "-e "
            "'ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'",
            ios,
        )
        self.assertNotIn('test -z "$(git status --short)"', ios)
        self.assertNotIn("upload-artifact", ios)
        uses = re.findall(r"(?m)^\s*-?\s*uses:\s*([^\s#]+)", self.flutter_source)
        self.assertEqual(len(uses), 7)
        self.assertTrue(
            all(re.fullmatch(r"[^@\s]+@[0-9a-f]{40}", action) for action in uses)
        )

    def test_xcode_feasibility_is_isolated_fictional_and_pinned(self):
        block = job_block(self.flutter_source, "ios_xcode_feasibility")
        for required in (
            "runs-on: macos-15",
            "timeout-minutes: 15",
            "DEVELOPER_DIR: /Applications/Xcode_26.3.app/Contents/Developer",
            "persist-credentials: false",
            "--no-cache-dir -r tools/requirements-ios-profile-intake.txt",
            "python -m unittest tools.tests.test_ios_xcode_feasibility -v",
            "python -m tools.ios_xcode_feasibility --rehearsal",
        ):
            self.assertIn(required, block)
        for forbidden in (
            "secrets.",
            "environment:",
            "upload-artifact",
            "actions/cache",
            "allowProvisioningUpdates",
            "continue-on-error",
            "security import",
            "secrets: inherit",
        ):
            self.assertNotIn(forbidden, block)
        self.assertEqual(block.count("--rehearsal"), 2)
        self.assertIn(
            "tools.tests.test_ios_xcode_feasibility",
            job_block(self.source, "deployment_tools"),
        )

    def test_fictional_signing_and_unsigned_product_archive_stay_separate(self):
        signing = job_block(self.flutter_source, "ios_xcode_feasibility")
        archive = job_block(self.flutter_source, "ios_compile_contract")
        self.assertIn(
            "python -m tools.ios_fictional_signing --diagnose-selection", signing
        )
        self.assertNotIn("python -m tools.ios_fictional_signing --rehearsal", signing)
        self.assertNotIn("DIAGNOSTIC_ONLY_SIGNING_GATE_NOT_SATISFIED", signing)
        self.assertIn(
            "run: python -m tools.ios_fictional_signing --diagnose-selection\n",
            signing,
        )
        self.assertNotIn("continue-on-error", signing)
        self.assertNotIn("|| true", signing)
        self.assertIn("tools.tests.test_ios_fictional_signing", signing)
        self.assertNotIn("flutter build", signing)
        for expected in (
            "runs-on: macos-15",
            "DEVELOPER_DIR: /Applications/Xcode_26.3.app/Contents/Developer",
            "persist-credentials: false",
            "flutter build ipa --release --no-codesign --no-pub",
            "build/ios/archive/Runner.xcarchive",
            "Products/Applications/Runner.app",
            "Print :ApplicationProperties:ApplicationPath",
            "Print :CFBundleShortVersionString",
            "Print :CFBundleVersion",
            "test ! -e build/ios/ipa",
            "UNSIGNED_FLUTTER_ARCHIVE_VERIFIED",
            "if: always()",
        ):
            self.assertIn(expected, archive)
        for forbidden in (
            "ios_fictional_signing",
            "ios_pkcs12_compatibility",
            "ios_profile_verification_runner",
            "security import",
            "secrets.",
            "environment:",
            "upload-artifact",
            "allowProvisioningUpdates",
        ):
            self.assertNotIn(forbidden, archive)
        self.assertIn(
            "tools.tests.test_ios_fictional_signing",
            job_block(self.source, "deployment_tools"),
        )

    def test_privacy_inventory_reuses_unsigned_build_without_publishing(self):
        block = job_block(self.flutter_source, "ios_compile_contract")
        marker = "- name: Inventory packaged privacy declarations without policy claims"
        self.assertIn(marker, block)
        self.assertLess(
            block.index("UNSIGNED_FLUTTER_ARCHIVE_VERIFIED"), block.index(marker)
        )
        self.assertLess(
            block.index(marker), block.index("- name: Remove fictional configuration")
        )
        self.assertIn("tools.tests.test_ios_privacy_inventory", block)
        step = block.split(marker, 1)[1].split("- name:", 1)[0]
        for required in (
            "working-directory: .",
            "python3 -m tools.ios_privacy_inventory",
            '--source-commit "$(git rev-parse HEAD)"',
            "clients/flutter_app/build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app",
            "ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved",
            "ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved",
        ):
            self.assertIn(required, step)
        for forbidden in (
            "flutter build",
            "secrets.",
            "upload-artifact",
            "continue-on-error",
            "|| true",
            "security",
            "codesign",
        ):
            self.assertNotIn(forbidden, step)

    def test_ios_project_and_runner_target_require_ios_15(self):
        source = IOS_PROJECT.read_text(encoding="utf-8")
        self.assertEqual(source.count("IPHONEOS_DEPLOYMENT_TARGET = 15.0;"), 6)
        for configuration in ("Debug", "Release", "Profile"):
            runner_configuration = re.search(
                rf"(?s)baseConfigurationReference = .*?buildSettings = \{{(.*?)"
                rf"\n\s*\}};\n\s*name = {configuration};",
                source,
            )
            self.assertIsNotNone(runner_configuration, configuration)
            self.assertIn(
                "IPHONEOS_DEPLOYMENT_TARGET = 15.0;",
                runner_configuration.group(1),
            )

    def test_sidefile_diagnostic_only_replaces_secret_free_probe(self):
        block = job_block(self.flutter_source, "ios_compile_contract")
        command = "python3 -m tools.ios_native_upload diagnose-sidefiles"
        self.assertEqual(self.flutter_source.count(command), 1)
        self.assertIn(command, block)
        self.assertNotIn("python3 -m tools.ios_native_upload probe", block)
        for forbidden in (
            "secrets.",
            "environment:",
            "continue-on-error",
            "ios_native_upload upload",
            "secrets: inherit",
        ):
            self.assertNotIn(forbidden, block)
        rehearsal = block.split(
            "- name: Rehearse iOS release lifecycle without credentials", 1
        )[1].split("- name:", 1)[0]
        self.assertNotIn("|| true", rehearsal)
        real = (ROOT / ".github/workflows/ios-native-signing.yml").read_text(
            encoding="utf-8"
        )
        self.assertIn("python -m tools.ios_native_upload probe", real)
        self.assertNotIn("diagnose-sidefiles", real)

    def test_private_profile_workflow_is_manual_and_separates_private_input(self):
        source = PROFILE_WORKFLOW.read_text(encoding="utf-8")
        self.assertRegex(source, r"(?m)^  workflow_dispatch:$")
        self.assertNotRegex(
            source,
            r"(?m)^  (?:push|pull_request|pull_request_target|workflow_run|workflow_call):",
        )
        for required in (
            "permissions:\n  contents: read",
            "runs-on: macos-15",
            "environment: ios-profile-verification",
            "github.run_attempt == 1",
            "github.sha == inputs.approved_sha",
            "github.ref == 'refs/heads/main'",
            "github.repository == 'r06521541/NTUBTOB-management-system'",
            "persist-credentials: false",
            "ref: ${{ github.sha }}",
            "--no-cache-dir -r tools/requirements-ios-profile-intake.txt",
            "if: always()",
        ):
            self.assertIn(required, source)
        self.assertEqual(source.count("${{ secrets."), 1)
        self.assertLess(source.index("--prepare"), source.index("${{ secrets."))
        self.assertLess(source.index("--verify"), source.index("--cleanup"))
        for forbidden in (
            "upload-artifact",
            "actions/cache",
            "secrets: inherit",
            "contents: write",
            "id-token: write",
            "self-hosted",
            "set -x",
        ):
            self.assertNotIn(forbidden, source)
        uses = re.findall(r"(?m)^\s*-?\s*uses:\s*([^\s#]+)", source)
        self.assertEqual(len(uses), 2)
        self.assertTrue(
            all(re.fullmatch(r"actions/[^@\s]+@[0-9a-f]{40}", x) for x in uses)
        )

    def test_private_profile_dependencies_are_hash_locked_binary_only(self):
        source = (ROOT / "tools" / "requirements-ios-profile-intake.txt").read_text(
            encoding="utf-8"
        )
        self.assertIn("--require-hashes", source)
        self.assertIn("--only-binary=:all:", source)
        logical = source.replace("\\\n", " ")
        versions = {
            "cryptography": "50.0.0",
            "asn1crypto": "1.5.1",
            "cffi": "2.1.1",
            "pycparser": "3.0",
            "typing-extensions": "4.16.0",
            "PyNaCl": "1.6.2",
        }
        packages = [
            line
            for line in logical.splitlines()
            if line and not line.startswith(("#", "--"))
        ]
        self.assertEqual(len(packages), len(versions))
        for package, version in versions.items():
            matches = [line for line in packages if line.startswith(package + "==")]
            self.assertEqual(len(matches), 1)
            self.assertTrue(matches[0].startswith(package + "==" + version + " "))
            self.assertRegex(matches[0], r"--hash=sha256:[0-9a-f]{64}")

    def test_ios_apple_bridge_registrar_fails_closed_when_unavailable(self):
        source = IOS_APP_DELEGATE.read_text(encoding="utf-8")
        self.assertIn("guard let appleRegistrar", source)
        self.assertIn('forPlugin: "AppleAuthorizationBridge"', source)
        self.assertIn("AppleAuthorizationBridge.register(with: appleRegistrar)", source)
        self.assertNotIn('registrar(forPlugin: "AppleAuthorizationBridge")!', source)

    def test_python_workflow_calls_flutter_conditionally(self):
        block = job_block(self.source, "flutter")
        self.assertIn("needs: classify", block)
        self.assertIn("needs.classify.outputs.full == 'true'", block)
        self.assertIn("needs.classify.outputs.flutter == 'true'", block)
        self.assertIn("uses: ./.github/workflows/flutter-tests.yml", block)
        self.assertIn(
            "native: ${{ needs.classify.outputs.full == 'true' || "
            "needs.classify.outputs.flutter_native == 'true' }}",
            block,
        )

    def test_platform_builds_run_only_for_native_flutter_changes(self):
        self.assertIn("      native:\n", self.flutter_source)
        self.assertIn("        default: true\n", self.flutter_source)
        for job in ("ios_xcode_feasibility", "ios_compile_contract"):
            with self.subTest(job=job):
                self.assertIn(
                    "    if: inputs.native\n",
                    job_block(self.flutter_source, job),
                )
        dart = job_block(self.flutter_source, "test")
        for step in ("Check formatting", "Analyze", "Run all tests"):
            with self.subTest(step=step):
                after = dart.split(f"- name: {step}\n", 1)[1]
                self.assertNotIn("if:", after.split("- name:", 1)[0])
        for step in ("Install Android API 36", "Build fake Android debug APK"):
            with self.subTest(step=step):
                after = dart.split(f"- name: {step}\n", 1)[1]
                self.assertTrue(after.startswith("        if: inputs.native\n"))

    def test_final_gate_is_stable_always_runs_and_observes_every_child(self):
        block = job_block(self.source, "final")
        self.assertIn("name: CI final gate", block)
        self.assertIn("if: always()", block)
        for job in (
            "classify",
            "quick",
            "quality",
            "flutter",
            "portal_data",
            "web_portal",
            "mobile_api",
            "game_broadcast",
            "notify_cron",
            "deployment_tools",
            "update_schedule",
            "line_webhook",
        ):
            self.assertIn(f"- {job}", block)
        self.assertIn("require_success classify", block)
        self.assertIn("require_success quality", block)
        self.assertIn("classification selected no execution path", block)
        self.assertIn("unselected job was not skipped", block)
        self.assertNotIn("uses:", block)

    def test_final_gate_script_accepts_skips_and_rejects_required_cancel(self):
        bash = shutil.which("bash")
        if os.name == "nt":
            git_bash = (
                Path(os.environ.get("ProgramFiles", "C:/Program Files"))
                / "Git/bin/bash.exe"
            )
            if git_bash.is_file():
                bash = str(git_bash)
        if bash is None:
            self.skipTest("bash is required for the workflow aggregate contract")
        probe = subprocess.run(
            [bash, "-c", "exit 0"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        if probe.returncode:
            self.skipTest("bash is installed but cannot start in this environment")

        block = job_block(self.source, "final")
        marker = "        run: |\n"
        script = "\n".join(
            line[10:] if line.startswith("          ") else line
            for line in block.partition(marker)[2].splitlines()
        )
        base_environment = dict(os.environ)
        for scope in (
            "DOCS_ONLY",
            "QUICK_ONLY",
            "FLUTTER",
            "PORTAL_DATA",
            "WEB_PORTAL",
            "MOBILE_API",
            "GAME_BROADCAST",
            "NOTIFY_CRON",
            "DEPLOYMENT_TOOLS",
            "UPDATE_SCHEDULE",
            "LINE_WEBHOOK",
            "FLUTTER_NATIVE",
            "FULL",
        ):
            base_environment[f"CI_SCOPE_{scope}"] = "false"
        for job in (
            "PORTAL_DATA",
            "WEB_PORTAL",
            "MOBILE_API",
            "GAME_BROADCAST",
            "NOTIFY_CRON",
            "DEPLOYMENT_TOOLS",
            "UPDATE_SCHEDULE",
            "LINE_WEBHOOK",
        ):
            base_environment[f"CI_RESULT_{job}"] = "skipped"
        base_environment.update(
            CI_RESULT_CLASSIFY="success",
            CI_RESULT_QUICK="success",
            CI_RESULT_QUALITY="skipped",
        )
        base_environment["CI_RESULT_FLUTTER"] = "skipped"

        def run_script(environment):
            return subprocess.run(
                [bash, "-c", script],
                env=environment,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )

        docs_environment = dict(base_environment, CI_SCOPE_DOCS_ONLY="true")
        self.assertEqual(run_script(docs_environment).returncode, 0)

        quick_environment = dict(base_environment, CI_SCOPE_QUICK_ONLY="true")
        self.assertEqual(run_script(quick_environment).returncode, 0)
        quick_environment["CI_SCOPE_WEB_PORTAL"] = "true"
        self.assertNotEqual(run_script(quick_environment).returncode, 0)

        full_environment = dict(base_environment, CI_SCOPE_FULL="true")
        full_environment["CI_RESULT_QUALITY"] = "success"
        for job in (
            "PORTAL_DATA",
            "WEB_PORTAL",
            "MOBILE_API",
            "GAME_BROADCAST",
            "NOTIFY_CRON",
            "DEPLOYMENT_TOOLS",
            "UPDATE_SCHEDULE",
            "LINE_WEBHOOK",
            "FLUTTER",
        ):
            full_environment[f"CI_RESULT_{job}"] = "success"
        self.assertEqual(run_script(full_environment).returncode, 0)
        full_environment["CI_RESULT_PORTAL_DATA"] = "cancelled"
        self.assertNotEqual(run_script(full_environment).returncode, 0)

        flutter_environment = dict(
            base_environment,
            CI_SCOPE_FLUTTER="true",
            CI_RESULT_QUALITY="success",
            CI_RESULT_FLUTTER="success",
        )
        self.assertEqual(run_script(flutter_environment).returncode, 0)
        for result in ("failure", "cancelled", "skipped"):
            with self.subTest(result=result):
                flutter_environment["CI_RESULT_FLUTTER"] = result
                self.assertNotEqual(run_script(flutter_environment).returncode, 0)

    def test_no_unreviewed_path_filter_action_is_used(self):
        self.assertNotRegex(self.source.lower(), r"paths?[-_/]filter")


if __name__ == "__main__":
    unittest.main()
