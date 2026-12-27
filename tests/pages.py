"""Writes the summary pages that GitHub shows for a test run. run.py calls this.

GitHub allows 1 MB per page, so output is cut and only the first failed cases show theirs.
"""
import os
import re
import time

PASSED, FAILED, MISSING = "✅", "❌", "⚠️"
MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()  # strftime depends on the language.
MOST_FAILED = 20  # Failed cases that show their output, and names an area passes on to the last job.
MOST_LINES = 60  # Lines of output that a failed case shows.


def utc(seconds=None):
    moment = time.gmtime(seconds)
    return time.strftime(f"%d-{MONTHS[moment.tm_mon - 1]}-%Y %H:%M:%S UTC", moment)


def clean(text):
    """One line without control characters or "##[", which GitHub reads as a command."""
    return re.sub(r"[^\t\x20-\x7e\xa0-\uffff]", "?", text).replace("##[", "## [")


def plain(text):
    """One line that Markdown shows as it is, also in a table."""
    return re.sub(r"[\\`*_\[\]<>|~&$]", lambda sign: f"&#{ord(sign[0])};", clean(text)[:500])


def block(lines):
    """The end of an output, in a code block that the output itself cannot close."""
    shown = [clean(line)[:300] for line in lines[-MOST_LINES:]] or ["(no output)"]
    if len(lines) > MOST_LINES:
        shown.insert(0, f"({len(lines) - MOST_LINES} earlier lines are only in the log)")
    text = "\n".join(shown)
    fence = "`" * max(3, 1 + max(map(len, re.findall("`+", text)), default=0))
    return f"{fence}text\n{text}\n{fence}\n"


def link(text, kind, path=""):
    """A link into the repository at the tested commit, or only the text when this is not GitHub."""
    server, repository, commit = (os.environ.get(f"GITHUB_{name}") for name in ("SERVER_URL", "REPOSITORY", "SHA"))
    if not (server and repository and commit):
        return plain(text)
    return f"[{plain(text)}]({server}/{repository}/{kind}/{commit}{path})"


def file_link(path):
    return link(path, "blob", f"/{path}")


def seconds_text(seconds):
    return "&lt;1s" if seconds < 1 else f"{seconds:.0f}s"


def table(heads, rows):
    """A Markdown table. Passed, Failed and Time are numbers, so they go to the right."""
    dashes = ["---:" if head in ("Passed", "Failed", "Time") else "---" for head in heads]
    return "".join("| " + " | ".join(map(str, row)) + " |\n" for row in [heads, dashes, *rows])


def total_row(passed, failed, seconds):
    return ["", "**Total**", f"**{passed}**", f"**{failed}**", f"**{seconds_text(seconds)}**"]


def folded(title, text):
    return f"\n<details><summary>{title}</summary>\n\n{text}\n</details>\n"


def head(good, title, passed, failed, seconds):
    failed = f"**{failed} failed**" if failed else "0 failed"
    started = utc(time.time() - seconds)
    return (f"## {PASSED if good else FAILED} {title}\n\n"
            f"**{passed} passed**, {failed}, {seconds_text(seconds)}. Started {started}.\n")


def write(text):
    """Adds text to the summary page of this job."""
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as page:
            page.write(text + "\n")


def area(title, results, seconds):
    """The page of an area. results are the test files that ran, see run_file in run.py."""
    failed = [(result, case) for result in results for case in result.cases if not case.passed]
    stopped = [result for result in results if result.problem]
    passed = sum(result.passed for result in results)

    page = head(not (failed or stopped), title, passed, len(failed), seconds)
    for result, case in failed[:MOST_FAILED]:
        page += (f"\n### {FAILED} {plain(f'{result.name}: {case.name}')}\n\n"
                 f"- **Testing:** {plain(case.name)}\n"
                 f"- **Expected:** {plain(case.expected)}\n"
                 f"- **Not met:** {plain('; '.join(case.unmet))}\n\n" + block(case.output))
    if failed[MOST_FAILED:]:
        page += "\n### More failed cases\n\n"
        page += "".join(f"- {plain(f'{result.name}: {case.name}')}\n" for result, case in failed[MOST_FAILED:])
    for result in stopped:
        page += f"\n### {FAILED} {plain(result.problem)}\n\n" + block(result.lines)

    rows = [[PASSED if result.good else FAILED, file_link(result.path), result.passed, result.failed,
             seconds_text(result.seconds)] for result in results]
    page += "\n" + table(["", "Test file", "Passed", "Failed", "Time"],
                         rows + [total_row(passed, len(failed), sum(result.seconds for result in results))])
    if len(results) > 1:
        page += "\nThe files run side by side, so their times add up to more than the run took.\n"
    for result in results:
        count = f"{len(result.cases)} cases" + (f", {result.failed} failed" if result.failed else "")
        cases = [[PASSED if case.passed else FAILED, plain(case.name), plain(case.expected)] for case in result.cases]
        page += folded(f"{result.name}, {count}", table(["", "Testing", "Expected"], cases))
    write(page)


def checks(files, findings, wrong, fine, seconds):
    """The page of Checks. findings has the lines of ShellCheck by file, wrong is what is not right with the areas."""
    page = head(not (findings or wrong), "Checks", f"{len(files) - len(findings)} files", len(findings), seconds)
    for path, lines in findings.items():
        page += f"\n### {FAILED} {file_link(path)}\n\n" + block(lines)
    if wrong:
        page += f"\n### {FAILED} Areas and test files\n\n" + "".join(f"- {plain(text)}\n" for text in wrong)
    else:
        page += f"\n{PASSED} {fine}\n"
    rows = [[FAILED if path in findings else PASSED, file_link(path)] for path in files]
    write(page + folded(f"ShellCheck, {len(files)} files", table(["", "File"], rows)))


def summary(good, headline, checks_result, areas):
    """The page of the last job. areas has the numbers by title, or None when an area gave no result."""
    given = [numbers for numbers in areas.values() if numbers]
    branch = os.environ.get("GITHUB_HEAD_REF") or os.environ.get("GITHUB_REF_NAME") or "unknown"
    commit = link((os.environ.get("GITHUB_SHA") or "unknown")[:7], "commit")
    checks_mark = {"success": PASSED, "failure": FAILED}.get(checks_result, MISSING)

    rows = [[checks_mark, "Checks", "", "", ""]]
    for title, numbers in areas.items():
        if numbers:
            rows.append([PASSED if numbers["good"] else FAILED, title, numbers["passed"], numbers["failed"],
                         seconds_text(numbers["seconds"])])
        else:
            rows.append([MISSING, f"{title}: no result", "", "", ""])
    rows.append(total_row(*(sum(numbers[key] for numbers in given) for key in ("passed", "failed", "seconds"))))

    page = f"## {PASSED if good else FAILED} {headline}\n\nCommit {commit}, branch {plain(branch)}, {utc()}\n\n"
    page += table(["", "Area", "Passed", "Failed", "Time"], rows)
    if any(numbers["names"] for numbers in given):
        page += "\n### Failed\n\n"
        for title, numbers in areas.items():
            names = numbers["names"] if numbers else []
            page += "".join(f"- {title}: {plain(name)}\n" for name in names)
            if names and numbers["failed"] > len(names):
                page += f"- {title}: more, see the summary of this area\n"
    if not good:
        page += "\nThe output is in the summary of the area that failed. An area without a result only has a log.\n"
    write(page)
