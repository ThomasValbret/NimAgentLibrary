"""Frozen language-diverse repair fixtures. Independent of candidate execution."""
SUBJECTS = ("amber", "birch", "cobalt", "dune", "elm", "frost",
            "garnet", "harbor", "iris", "juniper", "kite", "linden")
PREFIX = "catalogue-code-repair-"
CASES = tuple(PREFIX + "python-" + x for x in ("affine","clamp","floor","divide","modulo","threshold")) + tuple(
    PREFIX + x + "-affine" for x in ("typescript","javascript","rust","c","sql"))
FIRST_FAILURE_CASES = (PREFIX + "python-clamp-mission", PREFIX + "javascript-affine-mission")
REPORT_CASES = tuple(case + "-report" for case in FIRST_FAILURE_CASES)
SHELL_CASES = tuple(case + "-shell" for case in REPORT_CASES)
DELEGATE_CASES = tuple(case + "-delegate" for case in REPORT_CASES)
GUIDED_DELEGATE_CASES = tuple(case + "-delegate-guided" for case in REPORT_CASES)
ROOMY_DELEGATE_CASES = tuple(case + "-delegate-roomy" for case in REPORT_CASES)
EXTENDED_DELEGATE_CASES = tuple(case + "-delegate-extended" for case in REPORT_CASES)
ALL_DELEGATE_CASES = DELEGATE_CASES + GUIDED_DELEGATE_CASES + ROOMY_DELEGATE_CASES + EXTENDED_DELEGATE_CASES
# Keep the historical paired shell/delegation sets and their case order frozen.
TRANSFER_REPORT_CASES = (PREFIX + "python-threshold-mission-report",)
MISSION_CASES = FIRST_FAILURE_CASES + REPORT_CASES + SHELL_CASES + ALL_DELEGATE_CASES + TRANSFER_REPORT_CASES
ALL_CASES = CASES + MISSION_CASES
EXTENSIONS = {"python":".py","typescript":".ts","javascript":".js","rust":".rs","c":".c","sql":".sql"}


def delegation_profile(case):
    return ("guided" if case in GUIDED_DELEGATE_CASES else "roomy" if case in ROOMY_DELEGATE_CASES
            else "extended" if case in EXTENDED_DELEGATE_CASES else "")

def variant(case):
    if case not in ALL_CASES:
        raise ValueError("Unknown multilingual repair case")
    return tuple(case[len(PREFIX):].removesuffix("-guided").removesuffix("-roomy").removesuffix("-extended").removesuffix("-delegate").removesuffix("-shell").removesuffix("-report").removesuffix("-mission").split("-",1))


def body(lang, name, expr):
    if lang == "python": return f"def {name}(quantity: int) -> int:\n    return {expr}\n"
    if lang == "typescript": return f"export function {name}(quantity: number): number {{\n  return {expr};\n}}\n"
    if lang == "javascript": return f"function {name}(quantity) {{\n  return {expr};\n}}\n"
    if lang == "rust": return f"pub fn {name}(quantity: i64) -> i64 {{\n    {expr}\n}}\n"
    if lang == "c": return f"int {name}(int quantity) {{\n  return {expr};\n}}\n"
    if lang == "sql": return f"CREATE VIEW {name} AS\nSELECT quantity, {expr} AS result FROM inputs;\n"
    raise ValueError("Unknown language")


def expression(mode, values):
    a,b,c = values
    x = f"quantity * {a} + {b}"
    return {"affine":x,"clamp":f"min({x}, {c})","floor":f"max({x}, {c})",
            "divide":f"({x}) // {c}","modulo":f"({x}) % {c}",
            "threshold":f"{x} if quantity >= {c} else quantity"}[mode]


def value(mode, q, values):
    a,b,c = values
    x = q*a+b
    return {"affine":lambda:x,"clamp":lambda:min(x,c),"floor":lambda:max(x,c),
            "divide":lambda:x//c,"modulo":lambda:x%c,
            "threshold":lambda:x if q>=c else q}[mode]()


def rule(mode, subject, values):
    a,b,c = values
    extra = {"affine":".","clamp":f", capped at {c}.","floor":f", floored at {c}.",
             "divide":f", then floor-divide by {c}.","modulo":f", then take remainder modulo {c}.",
             "threshold":f" when quantity >= {c}; otherwise return quantity."}[mode]
    return f"{subject}: multiply by {a}, then add {b}" + extra


def test_expression(lang, n):
    if lang == "python": return f"int(quantity == {n})"
    if lang in ("typescript","javascript"): return f"quantity === {n} ? 1 : 0"
    if lang == "rust": return f"if quantity == {n} {{ 1 }} else {{ 0 }}"
    return f"quantity = {n}" if lang == "sql" else f"quantity == {n}"


def files(case, repetition, fixed, source_name, target_indices, coefficients):
    lang,mode = variant(case)
    targets = target_indices(case,repetition)
    rows = {}
    rules = ["Dispatch policy (quantity is a nonnegative integer)."]
    checks = []
    for i, subject in enumerate(SUBJECTS):
        a,b,c=coefficients(i,repetition)
        coeffs=(a,b,c)
        if not fixed and i in targets: coeffs=(a+1,b+2,c)
        rows[source_name(case,i,repetition)] = body(lang,subject+"Dispatch",expression(mode,coeffs))
        rules.append(rule(mode,subject,(a,b,c)))
        checks.append(body(lang,"check"+subject.capitalize()+"Dispatch",test_expression(lang,value(mode,3,(a,b,c)))))
    for i in range(48):
        rows[source_name(case,i,repetition,noise=True)] = body(lang,f"warehouseInventory{i:02d}",str(i))
    rows["policy.txt"] = "\n".join(rules)+"\n"
    rows["test_dispatch_contracts"+EXTENSIONS[lang]] = "".join(checks)
    return rows
