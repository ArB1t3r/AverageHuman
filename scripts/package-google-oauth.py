"""Package only Desktop OAuth client fields; never print credentials."""
import json
import os
import pathlib
import sys

output = pathlib.Path(sys.argv[1])
source = os.environ.get("AVERAGEHUMAN_GOOGLE_CLIENT_FILE")
if source:
    try:
        data = json.loads(pathlib.Path(source).read_text())["installed"]
        client_id = data["client_id"].strip()
        client_secret = data["client_secret"].strip()
        if not client_id.endswith(".apps.googleusercontent.com") or not client_secret:
            raise ValueError()
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        sys.exit("Invalid Google Desktop OAuth JSON. Download a Desktop app client from Google Cloud.")
    output.write_text(json.dumps({"installed": {"client_id": client_id, "client_secret": client_secret}}))
    print("Bundled Google Desktop OAuth client.")
else:
    output.unlink(missing_ok=True)
    if os.environ.get("AVERAGEHUMAN_REQUIRE_GOOGLE_CLIENT") == "1":
        sys.exit("Release requires AVERAGEHUMAN_GOOGLE_CLIENT_FILE.")
    print("Development build: Google sign-in requires publisher configuration.")
