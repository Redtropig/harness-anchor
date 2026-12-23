# Where code is fragile

Go through this list for the code in question. Each row is something no spec mentions and a green
suite can hide.

| In the code | What can go wrong | A test that shows it |
|---|---|---|
| A sum, counter or hash of fixed width | It overflows with many or large values | The same in a wider type, and compare. Values just below and above the limit |
| Indexes, `%`, ring buffers, slices | One too many or too few; what was full wraps around | 0, 1, capacity - 1, capacity, capacity + 1. Fill, empty, fill again |
| Something opened or allocated by hand | It leaks, or is freed twice, when copied, moved, or left by an error | Copy, move, assign to itself, fail halfway |
| Parsing input | Trailing rubbish or half a value is accepted | Empty, cut off, too long, a wrong character at the end. It has to be refused |
| Data shared between threads | Lost updates. A condition that held when it was checked, and no longer when it was used | Many threads, many rounds, and check that the condition really held |
| The empty case, the largest case, a failing disk or network | It crashes, or gives a wrong answer without a word | Each of them, with the failure forced |
| Floating point, conversion to a smaller type | Rounding, values out of range, NaN | Values at the edge of the range. Compare with exact arithmetic |
| Negative numbers, time zones, months, text outside ASCII | They were not thought of | One of each that the program can meet |
| A new implementation behind an old interface | Something callers relied on is gone: the order of equal items, what a second call does, a type | Record what the old one does before the change, and compare. Or test the property itself |
| Waiting, retrying, following references | It never ends, if the references form a circle or the condition already holds | A circle, a reference to itself, a condition that is already true. It has to return within a time limit, with an error if necessary |

## C and C++

Undefined behaviour often passes its tests. Look for signed overflow, shifts by the width of the type or
more, a reference or iterator into a container that has grown since, memory used after it was freed,
members nobody initialises, casts between unrelated pointer types. `/harness-anchor:sanitize` finds
these, but only on paths that a test takes.

## When there is no known right answer

- **A relation:** the same thing computed in another way, in another order, or in parts, has to agree.
- **A reference:** a slow and obviously correct version gets the same input.
- **A property:** what was written can be read back; sorting twice changes nothing; the parts add up.

Such tests hold no number that somebody worked out, so they also catch the mistake that the author of
the code and the author of the test have in common.
