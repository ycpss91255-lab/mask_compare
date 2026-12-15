import json
import math
import sys
from pathlib import Path


def compare(actual, expected):
    checks = []

    def check(field, value, target, tolerance=0):
        print(f"{field}：{value}／{target}／{tolerance}")
        if tolerance == "包含":
            checks.append(target in value)
        elif tolerance:
            checks.append(type(value) in (int, float) and math.isclose(
                value, target, rel_tol=0, abs_tol=tolerance))
        else:
            checks.append(value == target)

    check("ready", actual["ready"], True)
    results = actual["results"]
    check("results", len(results), 1)
    for request in ("normal", "skipped"):
        case = expected[request]
        statuses = [s for s in actual["statuses"] if s["request_id"] == request
                    and s["step"] == "mask_compare"]
        check(f"{request}.states", [s["state"] for s in statuses], case["states"])
        messages = [m for m in results if m["request_id"] == request]
        if request == "skipped":
            check("skipped.results", len(messages), 0)
            detail = statuses[-1]["detail"] if statuses else ""
            check("skipped.detail", detail, case["detail_contains"], "包含")
        else:
            check("normal.results", len(messages), 1)
            pairs = messages[0]["comparisons"] if messages else []
            check("normal.comparisons", len(pairs), 1)
            pair = pairs[0] if pairs else {}
            for field, target in case["comparison"].items():
                check(f"normal.{field}", pair.get(field), target,
                      1e-6 if isinstance(target, float) else 0)
    return all(checks)


if __name__ == "__main__":
    try:
        actual, expected = (json.loads(Path(p).read_text(encoding="utf-8"))
                            for p in sys.argv[1:])
        passed = compare(actual, expected)
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        print(error, file=sys.stderr)
        passed = False
    print("E2E PASS" if passed else "E2E FAIL")
    sys.exit(0 if passed else 1)
