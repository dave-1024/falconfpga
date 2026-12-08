> **Historical (ST-era record, retired 25 Nov 2026).** This note belongs to the ST/STE 68030 test bed and is kept as a dated record. It was true when it was written and may be out of date now. The current Falcon core and its status are on the [project front page](../../README.md) (build from **main**).

# F153 status (speed)

**Date:** 2026-11-05  
**Base:** a91ce2d (F152, still hung)  
**Change:** Decoder now has a priority path that consumes both words whenever OPCODE_RDY_2 is set, regardless of which fill branch would otherwise run. Queue and pipe stay in sync.

**Why:** F152 still hung. PIPE_FULL = 0 is not the same as "decoder will take the second word". If the one-shot fired while the decoder was in a different branch, the queue dropped two words and the pipe advanced one.

**Board check:** LOOPTEST TT-RAM + I-cache, then FrontBench from TT-RAM.
