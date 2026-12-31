"""Runs the test files side by side, and shows what every case tests, expects and gives.

tests/run.sh calls this; see that file for the usage. A test file prints a few fixed lines about
each case, see test_case in helpers.sh. This reads them, adds the time, and makes the table and the
summary page from them.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field

sys.dont_write_bytecode = True  # Keeps a __pycache__ folder out of the repository.
import pages

TESTS = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(TESTS)
GITHUB = "GITHUB_ACTIONS" in os.environ

# The areas of the tests. Each is a job in .github/workflows/test.yml with this title, and runs
# there with "tests/run.sh --step NAME". Every test file is in one of them, without its ".test.sh".
TITLES = {
    "install": "Install and options",
    "commands": "Commands, updates and downloads",
    "network": "Firewall and DNS",
    "uninstall": "Uninstall",
}
FILES = {
    "install": ["install", "names", "options", "sanity"],
    "commands": ["commands", "download", "menu"],
    "network": ["firewall", "dns"],
    "uninstall": ["uninstall"],
}
# SC3044 is off because ShellCheck takes our own "enable" function for a bash command.
SHELLCHECK = ["shellcheck", "-x", "-S", "warning", "-e", "SC3044"]
# An error of bash in a test file itself, such as "dns.test.sh: line 5: chek: command not found".
# Bash also gives a line number when a signal ends a program, which is no error.
BASH_ERROR = re.compile(r": line \d+: (?! *\d+ )")


@dataclass
class Case:
    name: str
    line: int
    started: float
    expected: str = ""
    unmet: list = field(default_factory=list)
    output: list = field(default_factory=list)
    passed: bool = False
    ended: float = 0


@dataclass
class Result:
    """What a test file gave. problem says why it stopped early, and lines is all it printed."""
    name: str
    path: str
    cases: list = field(default_factory=list)
    lines: list = field(default_factory=list)
    seconds: float = 0
    problem: str = ""

    @property
    def passed(self):
        return sum(case.passed for case in self.cases)

    @property
    def failed(self):
        return len(self.cases) - self.passed

    @property
    def good(self):
        return not (self.failed or self.problem)


def log(level, text, seconds=None):
    print(f"[{pages.utc(seconds)}] [{level}] {pages.clean(text)}")


def show_lines(lines):
    for line in lines:
        print(f"    | {pages.clean(line)}")


def annotate(lines, path="tests/run.py", line=1):
    """Shows an error at the top of the page of the run on GitHub, with a link to the file."""
    if GITHUB:
        text = "%0A".join(pages.clean(text).replace("%", "%25") for text in lines)
        print(f"::error file={path},line={line}::{text}")


def test_files():
    return sorted(name.removesuffix(".test.sh") for name in os.listdir(TESTS) if name.endswith(".test.sh"))


def run_file(name):
    """Runs one test file, and reads the lines that test_case, check and finish_case print."""
    result = Result(name, f"tests/{name}.test.sh")
    case, complete, started = None, False, time.time()
    process = subprocess.Popen(["bash", result.path], cwd=ROOT, stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    for raw_line in process.stdout:
        line = raw_line.decode(errors="replace").rstrip("\n")
        result.lines.append(line)
        begin = re.match(r"Testing at line (\d+): (.*)", line)
        if begin:
            case = Case(begin[2], int(begin[1]), time.time())
        elif line == "All cases ran.":
            complete = True
        elif not case:
            continue
        elif line.startswith("Not met: "):
            case.unmet.append(line.removeprefix("Not met: "))
        elif line.startswith("    | "):
            case.output.append(line.removeprefix("    | "))
        elif line.startswith("Expected: "):
            case.expected = line.removeprefix("Expected: ")
        elif line.startswith("Result: "):
            case.passed = not case.unmet
            case.ended = time.time()
            result.cases.append(case)
            case = None
        elif BASH_ERROR.search(line):
            case.unmet.append(f"the test file has no error of its own ({line})")
    exit_code = process.wait()
    result.seconds = time.time() - started
    if not complete:
        place = f"in the case '{case.name}'" if case else "between two cases"
        result.problem = f"{result.path} stopped early {place}, with exit code {exit_code}"
    elif not result.cases:
        result.problem = f"{result.path} has no cases"
    return result


def show_case(result, case):
    log("INFO", f"{result.name} | Testing: {case.name}", case.started)
    log("INFO", f"{result.name} | Expected: {case.expected}", case.started)
    word = "passed" if case.passed else "failed"
    log("SUCCESS" if case.passed else "ERROR",
        f"{result.name} | Result: {word} ({case.ended - case.started:.1f}s)", case.ended)
    if not case.passed:
        unmet = [f"Not met: {text}" for text in case.unmet]
        show_lines([*unmet, "Output:", *case.output])
        annotate([f"{result.name} | {case.name}", *unmet, "Output:", *case.output[-pages.MOST_LINES:]],
                 result.path, case.line)


def show(results, seconds):
    """Prints every case by file, and then the table. Returns whether all is good."""
    for result in results:
        title = f"{result.name}: {result.passed} passed, {result.failed} failed"
        # GitHub folds a group shut, so a file with a failed case is not put in one.
        folded = GITHUB and result.good
        if folded:
            print(f"::group::{title}")
        else:
            log("INFO" if result.good else "ERROR", title)
        for case in result.cases:
            show_case(result, case)
        if folded:
            print("::endgroup::")
        if result.problem:
            log("ERROR", result.problem)
            show_lines(result.lines[-pages.MOST_LINES:])
            annotate([result.problem, *result.lines[-pages.MOST_LINES:]], result.path)

    passed, failed = sum(result.passed for result in results), sum(result.failed for result in results)
    print(f"\n{'Test file':<18}{'Passed':>8}{'Failed':>8}{'Time':>9}")
    for result in results:
        print(f"{result.name:<18}{result.passed:>8}{result.failed:>8}{result.seconds:>8.1f}s")
    print(f"{'Total':<18}{passed:>8}{failed:>8}{sum(result.seconds for result in results):>8.1f}s\n")

    good = all(result.good for result in results)
    complete = sum(not result.problem for result in results)
    log("SUCCESS" if good else "ERROR",
        f"{passed} passed, {failed} failed, {complete}/{len(results)} files finished, {seconds:.0f}s")
    return good


def run_tests(names, step=None):
    log("INFO", f"Running side by side: {', '.join(names)}. Each line shows when its case started or ended.")
    sys.stdout.flush()
    started = time.time()
    with ThreadPoolExecutor(len(names)) as pool:
        results = list(pool.map(run_file, names))
    seconds = time.time() - started
    good = show(results, seconds)
    pages.area(TITLES.get(step, "Tests"), results, seconds)
    if step and os.environ.get("GITHUB_OUTPUT"):
        failed = [f"{result.name}: {case.name}" for result in results for case in result.cases if not case.passed]
        numbers = dict(good=good, passed=sum(result.passed for result in results), failed=len(failed),
                       seconds=round(seconds), names=failed[:pages.MOST_FAILED])
        with open(os.environ["GITHUB_OUTPUT"], "a") as outputs:
            outputs.write(f"{step}={json.dumps(numbers)}\n")
    return 0 if good else 1


def shell_files():
    """The files for ShellCheck. It reads tests/helpers.sh along with each test file."""
    fakes = []
    for name in sorted(os.listdir(os.path.join(TESTS, "fakes"))):
        with open(os.path.join(TESTS, "fakes", name)) as fake:
            if fake.readline() == "#!/bin/sh\n":
                fakes.append(f"tests/fakes/{name}")
    products = sorted(name for name in os.listdir(ROOT) if name.endswith(".sh"))
    return [*products, "tests/run.sh", *(f"tests/{name}.test.sh" for name in test_files()), *fakes]


def wrong_areas():
    """Finds test files and areas that would be left out on GitHub, or would run twice."""
    with open(os.path.join(ROOT, ".github", "workflows", "test.yml")) as file:
        workflow = file.read()
    matrix = re.findall(r"^ +- area: (.+)\n +name: (.+)$", workflow, re.M)
    jobs = re.findall(r"^  ([\w-]+):$", workflow.partition("\njobs:\n")[2], re.M)
    needs = re.findall(r"^    needs: \[(.*)\]$", workflow.partition("\n  summary:\n")[2], re.M)

    placed = [name for names in FILES.values() for name in names]
    wrong = [f"{name}.test.sh is in {placed.count(name)} areas instead of 1. See FILES in tests/run.py."
             for name in test_files() if placed.count(name) != 1]
    wrong += [f"There is no tests/{name}.test.sh. See FILES in tests/run.py."
              for name in placed if name not in test_files()]
    if sorted(matrix) != sorted(TITLES.items()) or set(TITLES) != set(FILES):
        wrong.append("The areas in test.yml are not the ones in TITLES and FILES in tests/run.py, "
                     "each once and with its title.")
    wrong += [f"The job areas in test.yml does not pass on the numbers of {step}." for step in FILES
              if f"\n      {step}: ${{{{ steps.test.outputs.{step} }}}}\n" not in workflow]
    if len(needs) != 1 or sorted(needs[0].split(", ")) != sorted(set(jobs) - {"summary"}):
        wrong.append("The job summary in test.yml does not need every other job.")
    return wrong


def checks():
    """The job Checks on GitHub: ShellCheck, and whether every test file is in one area."""
    if not shutil.which("shellcheck"):
        print("Install shellcheck first.", file=sys.stderr)
        return 2
    started, files, findings = time.time(), shell_files(), {}
    print("::group::ShellCheck" if GITHUB else "ShellCheck")
    for path in files:
        process = subprocess.run([*SHELLCHECK, path], cwd=ROOT, capture_output=True, text=True)
        log("ERROR" if process.returncode else "SUCCESS", path)
        if process.returncode:
            findings[path] = (process.stdout + process.stderr).strip().splitlines()
            show_lines(findings[path])
    if GITHUB:
        print("::endgroup::")
    log("ERROR" if findings else "SUCCESS",
        f"ShellCheck: {len(files) - len(findings)} files passed, {len(findings)} failed")
    for path, lines in findings.items():
        annotate(lines, path)

    wrong = wrong_areas()
    fine = f"All {len(test_files())} test files are in one area each."
    for text in wrong:
        log("ERROR", text)
        annotate([text])
    if not wrong:
        log("SUCCESS", fine)
    pages.checks(files, findings, wrong, fine, time.time() - started)
    return 1 if findings or wrong else 0


def summary():
    """The last job on GitHub: one page about all jobs. NEEDS has their results and outputs, as JSON."""
    needs = json.loads(os.environ.get("NEEDS") or "{}")
    outcomes = {job: needs.get(job, {}).get("result", "missing") for job in ["checks", "areas", *needs]}
    outputs = needs.get("areas", {}).get("outputs", {})
    areas = {title: json.loads(outputs.get(step) or "null") for step, title in TITLES.items()}

    given = {title: numbers for title, numbers in areas.items() if numbers}
    passed = sum(numbers["passed"] for numbers in given.values())
    failed = sum(numbers["failed"] for numbers in given.values())
    with_failures = [title for title, numbers in given.items() if numbers["failed"]]
    stopped = [title for title, numbers in given.items() if not numbers["good"] and not numbers["failed"]]
    silent = [title for title in areas if title not in given]

    wrong = []
    if with_failures:
        wrong.append(f"{failed} of {passed + failed} tests failed in {', '.join(with_failures)}")
    if stopped:
        wrong.append(f"Not every test ran in {', '.join(stopped)}")
    if silent:
        wrong.append(f"No result from {', '.join(silent)}")
    # A failed area ends its job with a failure too, so that is only news when the areas themselves are fine.
    jobs = [f"{'an area job' if job == 'areas' else job.capitalize()} ended with: {outcome}"
            for job, outcome in outcomes.items()
            if outcome != "success" and not (job == "areas" and wrong)]
    if jobs and not wrong:
        wrong = [f"All {passed} tests passed, but {' and '.join(jobs)}"]
    else:
        wrong += jobs

    print(f"{'Area':<34}{'Passed':>8}{'Failed':>8}{'Time':>8}")
    for title, numbers in areas.items():
        cells = "  no result"
        if numbers:
            cells = f"{numbers['passed']:>8}{numbers['failed']:>8}{numbers['seconds']:>7}s"
        print(f"{title:<34}{cells}")
    print()
    for text in wrong or [f"All {passed} tests passed"]:
        log("ERROR" if wrong else "SUCCESS", text)
    pages.summary(not wrong, ". ".join(wrong) or f"All {passed} tests passed", outcomes["checks"], areas)
    return 1 if wrong else 0


def main(arguments):
    if arguments == ["--checks"]:
        return checks()
    if arguments == ["--summary"]:
        return summary()
    if arguments[:1] == ["--step"]:
        if len(arguments) != 2 or arguments[1] not in FILES:
            print(f"--step needs one of: {', '.join(FILES)}", file=sys.stderr)
            return 2
        return run_tests(FILES[arguments[1]], arguments[1])
    unknown = [name for name in arguments if name not in test_files()]
    if unknown:
        print(f"No such test file: {', '.join(unknown)}. Use: {', '.join(test_files())}", file=sys.stderr)
        return 2
    return run_tests(arguments or test_files())


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
