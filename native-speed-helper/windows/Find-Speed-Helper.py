"""Find the signed helper. Only --launch prepares dependencies and starts XCTest."""
import argparse
import importlib.metadata
import json
import re
import subprocess
import sys

PACKAGE = "pymobiledevice3"
PIN = "11.24.0"
BUNDLE_ID = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9-]*(?:\.[a-zA-Z0-9-]+)*")
HELPER_NAME = "Locus Speed Helper"


def installed_version(package):
    try:
        return importlib.metadata.version(package)
    except importlib.metadata.PackageNotFoundError:
        return None


def find_helper(apps):
    # pymobiledevice3 11.24.0 keys the JSON object by installed bundle ID.
    # A sideloading tool may rewrite this ID while preserving the display name.
    if not isinstance(apps, dict):
        raise ValueError("Expected the installed app list as a JSON object.")
    matches = set()
    for identifier, info in apps.items():
        if not isinstance(info, dict) or not BUNDLE_ID.fullmatch(identifier):
            continue
        name = info.get("CFBundleDisplayName")
        if (re.search(r"locus.*nativespeed", identifier, re.IGNORECASE)
                or isinstance(name, str) and name.strip().casefold() == HELPER_NAME.casefold()):
            matches.add(identifier)
    if not matches:
        raise ValueError("Install the signed Locus Speed Helper IPA or supply -RunnerBundleId and its installed ID.")
    if len(matches) > 1:
        raise ValueError("Several helpers found. Choose one with -RunnerBundleId: " + ", ".join(sorted(matches)))
    return matches.pop()


def step(module, *args, on_error, capture=False):
    command = [sys.executable, "-P", "-m", module, *args]
    try:
        return subprocess.run(command, check=True, stdout=subprocess.PIPE if capture else None).stdout
    except subprocess.CalledProcessError:
        print(on_error, file=sys.stderr)
        raise


def run(options):
    if sys.version_info < (3, 12):
        raise ValueError("Native Speed requires Python 3.12 or newer.")
    runner = options.runner_bundle_id
    if runner and not BUNDLE_ID.fullmatch(runner):
        raise ValueError("Supply the installed helper's bundle identifier after -RunnerBundleId.")
    version = installed_version(PACKAGE)
    if options.check_only:
        print(f"{PACKAGE} installed: {version or 'no'}. Required: {PIN}.")
        if version != PIN:
            if not installed_version("pip"):
                raise ValueError("This Python needs pip to install the required dependency.")
            print(f"Normal startup will install {PACKAGE}=={PIN}.")
        print("Launcher checks passed. No packages installed or device commands run.")
        return

    if version != PIN:
        if not options.launch:
            raise ValueError(f"Use Start-Native-Speed.cmd to install {PACKAGE}=={PIN}.")
        print(f"Installing {PACKAGE}=={PIN}...", flush=True)
        step("pip", "install", f"{PACKAGE}=={PIN}",
             on_error="Could not install pymobiledevice3. Check pip and the network.")

    if not runner:
        try:
            data = step(PACKAGE, "apps", "list", "--type", "User", capture=True,
                        on_error="Could not list apps. Check USB trust and the Apple Mobile Device Service.")
            runner = find_helper(json.loads(data))
        except json.JSONDecodeError as exc:
            raise ValueError("Invalid app list. Select one unlocked iPhone and check USB trust.") from exc
    if not options.launch:
        print(runner)
        return

    print(f"Using helper {runner}. Preparing the developer disk image...", flush=True)
    step(PACKAGE, "mounter", "auto-mount",
         on_error="Could not mount developer image. Unlock the phone and check Developer Mode.")
    print("In RimoSpoof, select Native Speed and check the helper. Keep this window open.", flush=True)
    print("Stop the simulation and confirm it cleared before pressing Ctrl+C here.", flush=True)
    step(PACKAGE, "developer", "dvt", "xcuitest", runner,
         "--env", "USE_PORT=8100", "--env", "USE_IP=127.0.0.1",
         "--env", f"WDA_PRODUCT_BUNDLE_IDENTIFIER={runner}",
         on_error="Helper launch failed. Verify the signed helper and developer connection.")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check-only", action="store_true")
    mode.add_argument("--launch", action="store_true")
    parser.add_argument("--runner-bundle-id")
    options = parser.parse_args(argv)
    try:
        if options.launch:
            print("Unlock your iPhone, connect it by USB, and trust this PC.", flush=True)
        run(options)
    except subprocess.CalledProcessError as exc:
        return exc.returncode
    except (OSError, ValueError) as exc:
        print(str(exc), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
