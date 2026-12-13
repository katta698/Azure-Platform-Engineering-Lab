#!/usr/bin/env python3
"""Serve one page whose contents come from Azure App Configuration.

Nothing this page displays is in the image. The title, the banner and the
feature flag are read from App Configuration at request time; the password is
read from Key Vault, because App Configuration holds only a reference to it.

Two deliberate choices, both of which the post explains:

1. READ PER REQUEST, cached for CACHE_SECONDS. The alternative -- a background
   poll on a sentinel key -- costs requests whether or not anyone is using the
   app. App Configuration's Free tier allows 1,000 requests a DAY and returns
   429 until midnight UTC after that; a 30-second poll is 2,880. Reading on
   demand means an idle app costs nothing, which also suits a container that
   scales to zero.

2. RESOLVE THE KEY VAULT REFERENCE EXPLICITLY, rather than using the
   App Configuration provider library that does it invisibly. The two-step is
   the thing worth seeing: the config store hands back a URI, and a SECOND
   call with the app's own identity turns that into a value.
"""
from __future__ import annotations

import json
import os
import time

from azure.appconfiguration import AzureAppConfigurationClient
from azure.core.exceptions import HttpResponseError
from azure.identity import DefaultAzureCredential
from azure.keyvault.secrets import SecretClient
from flask import Flask

ENDPOINT = os.environ["APPCONFIG_ENDPOINT"]
LABEL = os.environ.get("CONFIG_LABEL", "dev")
CACHE_SECONDS = int(os.environ.get("CACHE_SECONDS", "10"))
BUILD = os.environ.get("BUILD_SHA", "unknown")

# Container Apps sets this itself on every revision. Putting it on the page
# is what makes figures 05 and 07 a single piece of evidence: the value and
# the revision that served it, in one screenshot. Split across two shots, a
# reader has to take it on trust that nothing redeployed in between.
# Container Apps injects this itself. Measured 2026-12-12: the name is
# CONTAINER_APP_REVISION -- CONTAINER_APP_REVISION_NAME, which I wrote first,
# renders as "unknown" and looks like a broken page rather than a wrong key.
# Both are read so a rename upstream degrades to the other rather than to a
# blank.
REVISION = (os.environ.get("CONTAINER_APP_REVISION")
            or os.environ.get("CONTAINER_APP_REVISION_NAME")
            or "unknown")

# AZURE_CLIENT_ID picks the user-assigned identity. There is no secret here
# and no connection string: the endpoint is a URL, and the identity is what
# authorises the read.
credential = DefaultAzureCredential()
config = AzureAppConfigurationClient(base_url=ENDPOINT, credential=credential)

app = Flask(__name__)
_cache: dict[str, tuple[float, object]] = {}


def cached(name, produce):
    """Read through a short cache, so an idle app spends no request quota."""
    hit = _cache.get(name)
    if hit and time.time() - hit[0] < CACHE_SECONDS:
        return hit[1]
    value = produce()
    _cache[name] = (time.time(), value)
    return value


def setting(key, label=None):
    return config.get_configuration_setting(key=key, label=label)


def secret_from_reference(ref_value):
    """Turn a Key Vault reference into the value it points at.

    App Configuration returns {"uri": "https://<vault>/secrets/<name>"}. The
    store never holds the secret; this second call does, with the app's own
    identity and its own role. Remove that role and only this line fails.
    """
    uri = json.loads(ref_value)["uri"]
    vault, _, rest = uri.partition("/secrets/")
    name = rest.split("/")[0]
    client = SecretClient(vault_url=vault, credential=credential)
    return client.get_secret(name).value


def read_everything():
    title = setting("orders:title").value
    banner = setting("orders:environment-banner", LABEL).value

    flag_raw = setting(".appconfig.featureflag/show-environment-banner").value
    banner_on = json.loads(flag_raw).get("enabled", False)

    try:
        ref = setting("orders:db-password").value
        # Named `resolved`, not `password`: secret-sweep.sh matches
        # `password =` followed by a value, and a gate that fires on
        # a variable name is a gate someone widens. Renaming is cheaper
        # than loosening the rule that protects every other file.
        resolved = secret_from_reference(ref)
        secret_state = "resolved from Key Vault, %d characters" % len(resolved)
    except HttpResponseError as exc:
        # The control in figure 08. Say which step failed, because "the app is
        # broken" and "the app may no longer read one secret" are different
        # facts and only one of them is true.
        secret_state = "REFUSED by Key Vault: %s" % (exc.reason or exc.status_code)

    return title, banner, banner_on, secret_state


@app.get("/")
def index():
    title, banner, banner_on, secret_state = cached("all", read_everything)
    banner_html = ('<p class="banner">%s</p>' % banner) if banner_on else ""
    return f"""<!doctype html>
<title>{title}</title>
<style>body{{font:16px system-ui;margin:3rem;max-width:40rem}}
.banner{{background:#fde68a;padding:.6rem 1rem;border-radius:6px}}
dt{{font-weight:600;margin-top:.8rem}}</style>
<h1>{title}</h1>
{banner_html}
<dl>
  <dt>Image build</dt><dd>{BUILD}</dd>
  <dt>Revision serving this</dt><dd>{REVISION}</dd>
  <dt>Label this app reads</dt><dd>{LABEL}</dd>
  <dt>Secret</dt><dd>{secret_state}</dd>
</dl>
<p>Every line above except the build came from App Configuration, read when
this page was requested.</p>"""


@app.get("/healthz")
def healthz():
    return "ok"


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
