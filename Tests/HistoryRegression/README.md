# The history, without the app

Three runners that compile the app's own history files (`sources`) with small
stand-ins for the rest (`Stubs.swift`). Each makes a fresh store and removes it
when it is done; none reads or writes the browser's own history or settings.

- `run.sh` holds what makes two addresses one page, and what the address field
  makes of them.
- `year.sh` runs `Tests/SearchTests/LongHistoryTests.swift`, the year kept
  beside the 2,000 places, in about fifteen seconds. The app's own test run has
  them too.
- `year.sh program …` is `Year.swift`, for what a test run has no time for:
  - `kill 150` writes and forgets pages in a child killed at any moment, and
    holds the next launch against what the child said was written.
  - `full FOLDER` fills the small disk FOLDER is on while visits are made.
  - `measure 100000` says what a history that long costs. Alone on the Mac.
