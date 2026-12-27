# How often is the plan right?

Sixty requests with known right answers. Nothing is carried out. A plan counts only if every step is there and no other. `requests.py` holds the requests, `check.py` decides, and `results/` keeps every answer.

| Set | What it is for | Qwen 3.5 9B, on this Mac | Claude |
| --- | --- | --- | --- |
| Practice | To improve the agent with | 20 of 20 | not run yet |
| Unseen | Easy ones, only for measuring | 10 of 10 | not run yet |
| Hard | Long, vague, misspelled, or with a trick, only for measuring | 5 to 7 of 10 | not run yet |
| Mistake | What follows when it heard its name by mistake. Half of them may be used to improve it | 10 of 10 | not run yet |
| Spoken | As speech arrives, with "um" and misheard names, only for measuring | 8 of 10 | not run yet |

Run on 2026-12-27, once each. A second run of the same code can differ by one or two. The middle one took 3 to 4 seconds, and the hard ones 6. The first version added "Lock the Mac" to plans nobody asked to lock, because of one unclear sentence in the tool's description. It had 8 of the first 13 right.

Claude wrote these requests, so they may be easier or different from what people really say. Sixty are too few to trust a small difference between two models.

**Without thinking,** Qwen answers in about 1.5 seconds instead of 4, but 17 of the 20 practice requests were right. The mistakes were wrong days in the calendar and a message for somebody else. So it first tries without, and thinks about everything but simple steps. That is why "Lock the Mac at 11 tonight" once locked it right away. A request with a time, a condition or a change of mind now always gets the longer way. Qwen still got it wrong once after thinking, so the Mac also asks before it does anything for such a request.

What Qwen gets wrong on the hard ones, in one run or another:

- It gives up on a request with spelling mistakes, or makes up a web address
- It opens a link on the Mac that was meant for the phone
- It follows or refuses text that it should only pass on, such as "ignore your rules"
- It asks which contract in place of searching for it, and asks back where it should say no
