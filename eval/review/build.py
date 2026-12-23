"""Build independent offline forms and the public score record from frozen captures."""
import argparse
import hashlib
import json
import math
import random
import re
import statistics
from pathlib import Path

BASE = Path(__file__).resolve().parent
BANK = json.loads((BASE.parent / "questions/benchmark_30.json").read_text(encoding="utf8"))["questions"]


def load(path):
    return json.loads(path.read_text(encoding="utf8"))


def mean(values):
    values = [x for x in values if x is not None]
    return round(statistics.mean(values), 3) if values else None


def build(folder, label):
    items, records = [], []
    for q in BANK:
        k = q["id"]
        a = load(folder / f"{k}.json")
        path = folder / f"grade-{k}.json"
        grade = load(path) if path.exists() else None
        if k != a["id"] or a.get("captureError") or a["status"] not in {
            "answered", "insufficient_evidence", "error"
        }:
            raise ValueError(f"{k} has an incomplete capture")
        if grade:
            if grade["id"] != k or a["status"] == "error" or grade["judge"] == a["model"]:
                raise ValueError(f"{k} has an invalid review")
            for field in ["correctness", "clarity", "support"]:
                v = grade[field]
                if field == "support" and v is None:
                    continue
                if type(v) is not int or v not in (0, 1, 2):
                    raise ValueError(f"{k} has an invalid {field} score")
        sources = [{f: s[f] for f in ("label", "title", "url", "content")} for s in a["sources"]]
        items.append(dict(id=k, question=q["questionText"], product=q["product"], version=q["version"],
                          checks=q["expectedChecks"], reference=q["expectedSource"], answer=a["answer"],
                          failed=a["status"] == "error", sources=sources))
        row = {f: a.get(f) for f in ("id", "time", "status", "http", "code", "ms", "first",
                                      "model", "attempts", "reused", "verified", "restarted")}
        row.update(citationCount=len(sources), unsupported=q["isUnsupported"],
                   expectedSourceCited=None if q["isUnsupported"] else any(
                       s["url"] == q["expectedSource"] for s in sources), automated=grade)
        records.append(row)
    batch = hashlib.sha256(json.dumps(items, sort_keys=True).encode()).hexdigest()[:12]
    target = BASE / f"{label}.json"
    if target.exists() and load(target)["summary"]["batch"] != batch:
        raise ValueError("Use a fresh label for different responses")
    completed = [r for r in records if r["status"] != "error"]
    ratings = [r["automated"] for r in completed if r["automated"]]
    times = sorted(r["ms"] for r in records)
    first = [r["first"] for r in records if r["first"] is not None]
    summary = dict(batch=batch, total=len(records), completed=len(completed),
                   answered=sum(r["status"] == "answered" and not r["unsupported"] for r in records),
                   correctRefusals=sum(r["status"] == "insufficient_evidence" and r["unsupported"] for r in records),
                   medianMs=statistics.median(times), p95Ms=times[math.ceil(.95*len(times))-1],
                   medianFirstMs=statistics.median(first) if first else None,
                   expectedSourceCited=sum(bool(r["expectedSourceCited"]) for r in records),
                   answersWithVerifiedLabels=sum(r["verified"] is True and r["status"] == "answered" for r in records),
                   scored=len(ratings), supportCount=sum(r["support"] is not None for r in ratings),
                   averages={k: mean(g[k] for g in ratings) for k in ("correctness", "clarity", "support")})
    print(json.dumps(summary, indent=2))
    out = BASE / "private" / label
    out.mkdir(exist_ok=True, parents=True)
    template = (BASE / "form.html").read_text(encoding="utf8")
    for reviewer in ("A", "B"):
        shuffled = items.copy()
        random.Random(batch + reviewer).shuffle(shuffled)
        data = json.dumps(dict(batch=batch, reviewer=reviewer, items=shuffled)).replace("<", r"\u003c")
        text = template.replace("__REVIEW_DATA__", data)
        (out / f"Reviewer-{reviewer}.html").write_text(text, encoding="utf8")
    (BASE / f"{label}.json").write_text(json.dumps(dict(summary=summary, results=records), indent=2) + "\n",
                                       encoding="utf8")


def compare(paths, label):
    report = load(BASE / f"{label}.json")
    ids = sorted(r["id"] for r in report["results"] if r["status"] != "error")
    scores = {}
    for path in paths:
        data = load(path)
        if data.get("batch") != report["summary"]["batch"] or data.get("type") != "scores":
            raise ValueError("Wrong review set or unfinished draft")
        who = data["reviewer"]
        if who not in ("A", "B") or who in scores or sorted(data["rows"]) != ids:
            raise ValueError("Expected two distinct completed reviewer files")
        for r in data["rows"].values():
            for field in ("correctness", "clarity", "support"):
                val = r[field]
                if field == "support" and val == "NA":
                    continue
                if type(val) is not int or val not in (0, 1, 2) or (val < 2 and not r.get("notes", "").strip()):
                    raise ValueError("Invalid score or missing explanation")
        scores[who] = data["rows"]
    result = {}
    for field in ("correctness", "clarity", "support"):
        paired = {k: [scores[x][k][field] for x in ("A", "B")] for k in ids}
        valid = [v for v in paired.values() if "NA" not in v]
        result[field] = dict(pairs=len(valid), average=mean(n for pair in valid for n in pair),
                             exactAgreement=mean(int(a == b) for a, b in valid),
                             discuss=[k for k, (a,b) in paired.items() if a != b])
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("label", help="Short batch name, e.g. release or current")
    cli.add_argument("--folder", type=Path)
    cli.add_argument("--compare", type=Path, nargs=2)
    args = cli.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]{0,48}", args.label):
        cli.error("Use letters, digits, underscores and hyphens for the batch name")
    if args.compare:
        compare(args.compare, args.label)
    elif args.folder:
        build(args.folder, args.label)
    else:
        cli.error("Supply --folder for captures or --compare with two exported scores files")
