Review the changes this pull request makes.

- Start from the diff, then read the surrounding code it interacts with.
- Report concrete problems: bugs, security issues, broken error handling,
  races, contradictions between code, tests and documentation, and missing
  tests for behavior that could plausibly break. For each, give the file and
  line, the input or state that goes wrong, and a suggested fix.
- Check each finding against the code before you report it, and run the
  relevant tests where that settles a question. Say what you could not
  verify.
- Skip style nits, praise and restating the diff.

Start with a one-line verdict, then list the findings, most severe first.
If you found no problems, say so and stop.
