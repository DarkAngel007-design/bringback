# Protocol, version 1

The messages the phone, the Mac and the agent agree on. The schemas are the source of truth.

- `schemas/` has one JSON Schema per message type, plus `common.schema.json` for shared parts
- `examples/valid/` has one message of each type that must be accepted
- `examples/invalid/` has one message of each type that must be refused, each with exactly one mistake

## Messages

| Type | Direction | Says |
| --- | --- | --- |
| `file.offer` | Either way | I have a file for you. Here are its name, size and SHA-256 |
| `job.create` | Phone to Mac | Do this with these files |
| `job.status` | Mac to phone | The job is now in this state |
| `plan.review` | Mac to phone | Here is the plan and the model it uses. Approve it? |
| `plan.decision` | Phone to Mac | Approve or reject that exact plan |
| `job.result` | Mac to phone | The job is done, and these are its files |
| `error` | Either way | This went wrong, and here is what to do next |

Messages travel over a WebSocket. File bytes do not: after a `file.offer`, the sender uploads the bytes over HTTPS to the other device.

## Rules

- **Unknown fields are refused.** A typo fails at once. The price is that any new field, even an optional one, needs a new `v`
- **The phone picks the `job_id`.** Sending `job.create` again after a lost connection cannot start a second job
- **IDs and file names cannot contain a path.** The receiver must still check a name before writing to disk
- **An approval names its plan.** A changed plan gets a new `plan_id`, so an old approval cannot start it
- **Some rules are beyond a schema.** For example, `step` must not be larger than `total_steps`. The code that reads a message must check those

Patterns avoid `$`, because in Python it also matches just before a final line break. `not` with a list of forbidden characters means the same thing in every language.

## Changing a message

1. Change the schema and both of its examples
2. Raise `v`, and keep the old version working for one release. Before the first release, version 1 can still change
3. Run `uv run pytest`
4. Add a line to `CHANGELOG.md`

The test uses [`jsonschema`](https://github.com/python-jsonschema/jsonschema), the standard Python validator with full support for the 2020-12 draft. It is a development tool only and ships with nothing.
