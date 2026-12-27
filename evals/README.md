# How often is the plan right?

Fifty requests with known right answers. Nothing is carried out. A plan counts only if every step is there and no other. `requests.py` holds the requests, `check.py` decides, and `results/` keeps every answer.

| Set | What it is for | Qwen 3.5 9B, on this Mac | Claude |
| --- | --- | --- | --- |
| Practice | To improve the agent with | 20 of 20 | not run yet |
| Unseen | Easy ones, only for measuring | 10 of 10 | not run yet |
| Hard | Long, vague, misspelled, or with a trick, only for measuring | 3 of 10 | not run yet |
| Spoken | As speech arrives, with "um" and misheard names, only for measuring | 9 of 10 | not run yet |

Run on 2026-12-27, once each. The first version added "Lock the Mac" to plans nobody asked to lock, because of one unclear sentence in the tool's description. It had 8 of the first 13 right.

Claude wrote these requests, so they may be easier or different from what people really say. Fifty are too few to trust a small difference between two models.

What Qwen gets wrong on the hard ones:

- It gives up on a request with spelling mistakes
- It opens a link on the Mac that was meant for the phone
- It follows or refuses text that it should only pass on, such as "ignore your rules"
- It asks which contract in place of searching for it, and asks back where it should say no
