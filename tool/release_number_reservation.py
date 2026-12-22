"""Append-only GitHub build-number ledgers, one orphan branch per brand."""
from __future__ import annotations

from http.client import HTTPException, HTTPSConnection
import json
import re
import time

from release_build_number import BuildNumberError, FLAVORS, MAX_BUILD_NUMBER, integer, resolve
from release_request import REPOSITORY, source_ref, source_sha


# Includes partial uploads from #221, #244 and #245 even after draft retention.
LAST_USED = {"brand_a": 63, "brand_b": 64}
PREFIX = "xf-release-numbers/"
ATTEMPTS = 5


class APIError(BuildNumberError):
    def __init__(self, status):
        self.status = status
        super().__init__(f"Reservation API failed ({status})")


class GitHub:
    """Fixed host/repository, no redirects, no secrets or response bodies in errors."""

    def __init__(self, token):
        if not isinstance(token, str) or not re.fullmatch(r"[!-~]+", token):
            raise BuildNumberError("Reservation requires GH_TOKEN")
        self.headers = {"Authorization": f"Bearer {token}", "User-Agent": "xf-release-numbers",
                        "Content-Type": "application/json", "X-GitHub-Api-Version": "2022-11-28"}

    def __call__(self, path, *, method="GET", data=None, raw=False):
        conn = HTTPSConnection("api.github.com", timeout=30)
        accept = "application/vnd.github.raw+json" if raw else "application/vnd.github+json"
        try:
            conn.request(method, f"/repos/{REPOSITORY}/{path}",
                         json.dumps(data) if data is not None else None,
                         {**self.headers, "Accept": accept})
            response = conn.getresponse()
            if response.status not in (200, 201):
                raise APIError(response.status)
            body = response.read().decode("utf-8")
            return body if raw else json.loads(body)
        except (OSError, HTTPException, UnicodeError, json.JSONDecodeError):
            raise APIError("unconfirmed") from None
        finally:
            conn.close()


def pages(api, endpoint):
    for page in range(1, 1001):
        items = api(f"{endpoint}?per_page=100&page={page}")
        if not isinstance(items, list) or not all(isinstance(item, dict) for item in items):
            raise BuildNumberError("Invalid repository listing")
        yield from items
        if len(items) < 100:
            return
    raise BuildNumberError("Incomplete repository listing")


def floor(api, brand, ref):
    """Branch files hold *next* numbers; draft and published tags hold *used* ones."""
    candidate = LAST_USED[brand] + 1
    for release in pages(api, "releases"):
        tag = release.get("tag_name")
        if not isinstance(tag, str):
            raise BuildNumberError("Invalid release listing")
        if tag.startswith(f"pkg-{brand}-b"):
            match = re.fullmatch(rf"pkg-{brand}-b([0-9]+)-r[1-9][0-9]*-a[1-9][0-9]*", tag)
            if not match:
                raise BuildNumberError("Unrecognized release number tag")
            candidate = max(candidate, integer(match[1]) + 1)

    main_seen = False
    for branch in pages(api, "branches"):
        name = branch.get("name")
        if not isinstance(name, str) or not isinstance(branch.get("commit"), dict):
            raise BuildNumberError("Invalid branch listing")
        if name.startswith(PREFIX):
            continue
        sha = source_sha(branch["commit"].get("sha"))
        try:
            value = api(f"contents/scripts/build_number.{brand}.txt?ref={sha}", raw=True)
        except APIError as error:
            # Some historical branches predate per-brand counters.
            if error.status == 404 and name != "main" and ref != f"refs/heads/{name}":
                continue
            raise
        main_seen |= name == "main"
        candidate = max(candidate, integer(value.strip(), maximum=MAX_BUILD_NUMBER + 1))
    if not main_seen:
        raise BuildNumberError("Missing main branch counter")
    return candidate


def run_id(value):
    if not isinstance(value, str) or not re.fullmatch(r"[1-9][0-9]{0,19}", value):
        raise BuildNumberError("Invalid release run ID")
    return value


def read_ledger(api, brand):
    branch = f"heads/{PREFIX}{brand}"
    try:
        result = api(f"git/ref/{branch}")
    except APIError as error:
        if error.status == 404:
            # Only POST create is permitted without a tip. A hidden existing ref
            # will reject this operation; never fall back to a blind PATCH.
            return None, {}
        raise
    if (not isinstance(result, dict) or result.get("ref") != "refs/" + branch
            or not isinstance(result.get("object"), dict) or result["object"].get("type") != "commit"):
        raise BuildNumberError("Invalid reservation branch")
    tip = source_sha(result["object"].get("sha"))
    content = api(f"contents/reservations.json?ref={tip}", raw=True)
    try:
        state = json.loads(content)
    except json.JSONDecodeError:
        raise BuildNumberError("Unreadable reservation ledger") from None
    if (not isinstance(state, dict) or state.get("schema") != "xf-numbers-v1"
            or state.get("brand") != brand or not isinstance(state.get("runs"), list)
            or not state["runs"]):
        raise BuildNumberError("Invalid reservation ledger")
    runs = {}
    previous = 0
    for item in state["runs"]:
        if not isinstance(item, dict) or set(item) != {"run", "sha", "ref", "number"}:
            raise BuildNumberError("Invalid reservation record")
        run = run_id(item["run"])
        source_sha(item["sha"])
        source_ref(item["ref"])
        number = item["number"]
        if run in runs or type(number) is not int or not previous < number <= MAX_BUILD_NUMBER:
            raise BuildNumberError("Invalid reservation sequence")
        previous = number
        runs[run] = item
    return tip, runs


def append(api, brand, tip, runs, record):
    """Create unreachable objects first. The only visible write is the ref CAS."""
    state = {"schema": "xf-numbers-v1", "brand": brand, "runs": [*runs.values(), record]}
    tree = api("git/trees", method="POST", data={"tree": [{
        "path": "reservations.json", "mode": "100644", "type": "blob",
        "content": json.dumps(state, separators=(",", ":")) + "\n",
    }]})
    identity = {"name": "anonymous", "email": "anonymous@users.noreply.github.com"}
    commit = api("git/commits", method="POST", data={
        "message": f"[xfork] chore(build): reserve {brand} {record['number']} for run {record['run']}",
        "tree": source_sha(tree["sha"]), "parents": [tip] if tip else [],
        "author": identity, "committer": identity,
    })
    sha = source_sha(commit["sha"])
    branch = f"heads/{PREFIX}{brand}"
    if tip is None:
        api("git/refs", method="POST", data={"ref": "refs/" + branch, "sha": sha})
    else:
        # A concurrent winner is a sibling, never an ancestor of this commit.
        api("git/refs/" + branch, method="PATCH", data={"sha": sha, "force": False})


def reserve(api, brand, current, requested, sha, ref, run):
    identity = {"run": run_id(run), "sha": source_sha(sha), "ref": source_ref(ref)}
    if brand not in FLAVORS or ref.startswith("refs/heads/" + PREFIX):
        raise BuildNumberError("Invalid reservation source")
    resolve(current, requested)
    for attempt in range(ATTEMPTS + 1):
        try:
            tip, runs = read_ledger(api, brand)
            if run in runs:
                record = runs[run]
                if (record["sha"] != sha or record["ref"] != ref
                        or requested and integer(requested) != record["number"]):
                    raise BuildNumberError("Run conflicts with its existing reservation")
                return record["number"]
            if attempt == ATTEMPTS:
                break
            last = next(reversed(runs.values()))["number"] if runs else 0
            candidate = max(integer(current), floor(api, brand, ref), last + 1)
            if candidate > MAX_BUILD_NUMBER:
                raise BuildNumberError("Build number range exhausted")
            if requested and integer(requested) < candidate:
                raise BuildNumberError(f"Requested number unavailable; minimum is {candidate}")
            number = integer(requested) if requested else candidate
            append(api, brand, tip, runs, {**identity, "number": number})
        except APIError as error:
            if error.status not in (409, 422, "unconfirmed", 500, 502, 503, 504):
                raise
            if attempt == ATTEMPTS:
                break
            time.sleep(2 ** attempt / 4)
        # Even a successful POST is confirmed from the branch. A timeout,
        # concurrent winner or rerun takes exactly the same recovery path.
    raise BuildNumberError("Reservation unconfirmed; retry this run without changing inputs")
