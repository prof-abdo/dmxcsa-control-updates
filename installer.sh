#!/bin/sh
set -eu
umask 077
if [ "$(id -u)" != 0 ]; then
    echo "Run as root on the Enigma2 receiver." >&2
    exit 1
fi
if command -v opkg >/dev/null; then
    ext=ipk
elif command -v dpkg >/dev/null; then
    ext=deb
else
    echo "No opkg or dpkg found." >&2
    exit 1
fi
if command -v python3 >/dev/null; then
    py=python3
else
    py=python
fi
for cmd in "$py" openssl wget; do
    command -v "$cmd" >/dev/null || { echo "Missing: $cmd" >&2; exit 1; }
done
echo "dmxcsa Control: checking the latest signed GitHub release ($ext)..."
"$py" - "$ext" <<'PY'
from __future__ import print_function
import base64, hashlib, json, os, re, shutil, subprocess, sys, tempfile

public_key = b"""-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAwBvOYC+jNXzLPjYuLceG
QCxTQetGv7FLeRopS5NR0nRp2335ZnfiuDEDfpEfmGnmhAa6x3gS5QNJzkWrKimv
TBPbKFSja8BB0nLUvRLARVfXgF96bxadZLF2q8S6Xk6JEOqotyr2YdcBbciZcr8t
GFCF+/RTdM5HEv1XvHxPKkEofGY2AflLf69nwqPGaj3M8h4L6vnYfaobSqvuOg27
iRoL1DB08D9P9EcbeHlbTM35gaJID45LXMiulCevEdDoQG2SZczIofu4jQz9Tb9i
hF/8N7RQAVgd4lSkcBiAFJLnq9oG0MxZ0559e5yi/H+1GTgZGFplRjlz37J75hvD
7KmkM39Rx9UgdTJ2xPJbmPt8J6SkSNApLTpXqZf+wSj7IYXqwPfSwFBd1FjVu7rJ
UhqYgT+Q7OcdiD2orAXZ+r3GLAlg4QuN7Ah/+0GVyHOQC7B7rgt/QYbkShPZ+Z/x
E+ZRTck43KYKIMCSXslGx60YNUqcD3mwdjDF73BbVOybAgMBAAE=
-----END PUBLIC KEY-----
"""
feed = "https://github.com/prof-abdo/dmxcsa-control-updates/releases/"
package = "enigma2-plugin-extensions-dmxcsacontrol"
ext = sys.argv[1]
tmp = tempfile.mkdtemp(prefix="dmxcsa-install-")

def fetch(path):
    return subprocess.check_output(["wget", "-T", "30", "-qO-", feed + path])

try:
    envelope = json.loads(fetch("latest/download/update.json").decode("utf-8"))
    payload = envelope["payload"].encode("ascii")
    key, sig = [os.path.join(tmp, name) for name in ("public.pem", "signature")]
    with open(key, "wb") as out:
        out.write(public_key)
    with open(sig, "wb") as out:
        out.write(base64.b64decode(envelope["signature"]))
    verify = subprocess.Popen(["openssl", "dgst", "-sha256", "-verify", key, "-signature", sig],
                              stdin=subprocess.PIPE)
    verify.communicate(payload)
    if verify.returncode:
        sys.exit("Invalid release signature.")
    info = json.loads(payload.decode("ascii"))
    release = info["version"]
    if not re.match(r"^[0-9]+\.[0-9]+\.[0-9]+\Z", release):
        sys.exit("Invalid release version.")
    manager = "opkg" if ext == "ipk" else "dpkg"
    status = subprocess.Popen([manager, "status" if ext == "ipk" else "-s", package],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE).communicate()[0].decode("utf-8", "replace")
    current = re.search(r"^Version:\s*([0-9]+\.[0-9]+\.[0-9]+)$", status, re.M)
    if current and re.search(r"^Status: .* ok installed$", status, re.M):
        if tuple(map(int, current.group(1).split("."))) >= tuple(map(int, release.split("."))):
            print("dmxcsa Control v%s is already up to date." % current.group(1))
            sys.exit(0)
    name = "%s_%s_all.%s" % (package, release, ext)
    print("Downloading " + name)
    data = fetch("download/v%s/%s" % (release, name))
    if hashlib.sha256(data).hexdigest() != info[ext]:
        sys.exit("Package checksum mismatch.")
    path = os.path.join(tmp, name)
    with open(path, "wb") as out:
        out.write(data)
    subprocess.check_call([manager, "install" if ext == "ipk" else "-i", path])
    print("dmxcsa Control v%s installed. Restart the Enigma2 GUI to activate." % release)
except Exception as error:
    sys.exit("Installation failed: %s" % error)
finally:
    shutil.rmtree(tmp, ignore_errors=True)
PY
