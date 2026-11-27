# Performance measurements

Recorded November 2, 2026, during the optimization pass.

On the local encrypted 10,000-message / 4,000-thread fixture:

| Measurement | Result |
| --- | --- |
| Cursor pages 1–30 median | 1.09 ms |
| Cursor pages 1–30 P95 | 1.24 ms |
| Cursor pages 1–30 maximum | 1.40 ms |
| Full first-page list + counts, warm median | 4.19 ms |
| Search warm medians | 2.56–12.71 ms |

These are local database measurements, not end-to-end frame or network latency guarantees. Cold disk behavior, very large real mailboxes, and long-running WebKit memory use still require Instruments measurements on representative user workloads. Reader readiness, privacy policy, quote folding and dark appearance continue to have their existing regression tests.

Measured with the serialized Release performance suite on the development Mac. The original record does not specify the hardware model. These historical figures are not newly rerun measurements.

Relevant tests are in `Tests/AverageHumanCoreTests/`. Run `bash scripts/test.sh` to run the functional tests followed by Release performance tests.
