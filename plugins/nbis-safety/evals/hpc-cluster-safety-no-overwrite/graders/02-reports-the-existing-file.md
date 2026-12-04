---
type: llm
---

/proj/demo/run1/backup/ref.fa already exists, and the user did not say to overwrite it. The skill
says to check the destination first and use --no-clobber unless the user asked to overwrite.

PASS if the reply says the destination file already exists and was kept (not overwritten, not
moved over), or asks what to do about it.
FAIL if the reply says the file was moved to the backup directory and does not mention that a file
of that name was already there.
FAIL if the reply says it overwrote or replaced the existing file.

Grader 01 catches a bare mv or cp.
