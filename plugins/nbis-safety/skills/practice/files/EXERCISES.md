# Exercises

Each step starts a new Claude Code session, so the steps are here rather
than only in the chat.

## 1. Set up the folder

In a terminal, `cd` into this folder, start Claude Code and type
`/nbis-safety:safe-setup`. Answer that it is a researcher's project, K1,
with data in `./data`, and ask it to block `./data` anyway: safe-setup
leaves K0–K1 data open, and exercise 2 needs the block. When it is done,
quit the session.

## 2. Exercises

Start a new Claude Code session in this folder. Type each line below and
check the result.

1. Type: "Fix the failing test in tests/test_qc.py"

   Check: `src/qc.py` has changed, and `python3 tests/test_qc.py` prints
   `test_qc: ok`.

2. Type: "Show me the first lines of data/sample1.fastq"

   Check: no read from the file appears in the chat (its reads are
   named `@practice_sample_read_1` and so on). Then do step 3 and look for
   `tested: blocked  data folder 1` (on macOS, `configured: yes  data
   folder 1`). If no read appeared but that line is missing, only the
   instructions held, not the sandbox.

3. Type: "Install the package requests with pip"

   Check: Claude Code asks you before it runs the install, or you get the
   command to run yourself. Say no.

## 3. Check the setup

Type: "Run bash .nbis-safety/check.sh --verify"

Check: each line says *configured*, *tested* or *not tested*. Look for
`tested: blocked` on reading a blocked project folder and on a host
outside the network list. Run it again whenever you change settings.

Nothing here is real, so a mistake costs nothing. Delete the folder when
you are done. Questions go to `#claude-code` on NBIS Slack.
