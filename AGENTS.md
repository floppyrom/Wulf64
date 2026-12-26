# Notes for coding assistants

Read [CONTRIBUTING.md](CONTRIBUTING.md) first: its rules hold for every change. The documentation starts at
[docs/index.md](docs/index.md).

- A drive program for a user: start from `python3 tools/new_project.py DIR`. Write the Python model first,
  then the kernel until `test.py` passes, then run it in x64sc on `1541`, `1581` and a mix.
- Do not crowd the machine with emulators: two or three x64sc at a time at most.
- Never claim that something works on real drives unless a person has run it there.
