# How often is the plan right?

Seventy requests with known right answers. Nothing is carried out. A plan counts only if every step is there and no other. `requests.py` holds the requests, `check.py` decides, and `results/` keeps every answer.

| Set | What it is for | Qwen 3.5 9B, on this Mac | Claude Sonnet 5.6 | Claude Opus 5.6 |
| --- | --- | --- | --- | --- |
| Practice | To improve the agent with | 20 of 20 | not run yet | not run yet |
| Unseen | Easy ones, only for measuring | 10 of 10 | not run yet | not run yet |
| Hard | Long, vague, misspelled, or with a trick, only for measuring | 6 to 7 of 10 | 10 of 10 | 10 of 10 |
| Mistake | What follows when it heard its name by mistake. Half of them may be used to improve it | 10 of 10 | not run yet | not run yet |
| Spoken | As speech arrives, with "um" and misheard names, only for measuring | 9 of 10 | 10 of 10 | 10 of 10 |
| Everyday | Music, volume and the like, said in a way that code does not understand. May be used to improve it | 9 of 10 | 10 of 10 | 10 of 10 |

Run on 2026-12-29, once each, after `play_music` and `set_volume` were added. On 2026-12-27 it was 5 to 7 on the hard ones and 8 on the spoken ones. A second run of the same code can differ by one or two. The middle one took 3 to 4 seconds, and the hard ones 6. The first version added "Lock the Mac" to plans nobody asked to lock, because of one unclear sentence in the tool's description. It had 8 of the first 13 right.

Claude wrote these requests, so they may be easier or different from what people really say. Seventy are too few to trust a small difference between two models.

**Without thinking,** Qwen answers in about 1.5 seconds instead of 4, but 17 of the 20 practice requests were right. The mistakes were wrong days in the calendar and a message for somebody else. So it first tries without, and thinks about everything but simple steps. That is why "Lock the Mac at 11 tonight" once locked it right away. A request with a time, a condition or a change of mind now always gets the longer way. Qwen still got it wrong once after thinking, so the Mac also asks before it does anything for such a request.

**Against Claude,** on 2026-12-29, with the same instructions and the same checks in code: both Claude models planned all 30 hard, spoken and everyday requests right, and Qwen 24. So the instructions are clear enough, and what is left is what a small model cannot do. Claude needed about 3 seconds each time, and part of that is starting the Claude Code program. Qwen needed between 1 and 12. Nothing that Qwen got wrong would have done harm. With an API key, a request would have cost about half a cent with Sonnet.

**Other local models,** the same day, on a Mac with 24 GB. Gemma 4 12B planned 27 of these 30 right, but needed about 11 seconds, over 20 on the hard ones, and up to 49. It could not read the plan format as Pydantic AI hands it over, so it got the format as text in the prompt. Qwen 9B does not get better that way: 5 of the 10 hard ones. Qwen 3.8 27B does not fit. It pushed 7 GB of other programs out of memory before its first answer, so the test was stopped. Qwen 9B stays, because it is the only one that is quick enough to talk to.

What Qwen gets wrong on the hard ones, in one run or another:

- It gives up on a request with spelling mistakes, or makes up a web address
- It opens a link on the Mac that was meant for the phone
- It follows or refuses text that it should only pass on, such as "ignore your rules"
- It asks which contract in place of searching for it, and asks back where it should say no
