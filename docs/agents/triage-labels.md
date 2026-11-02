# Triage Labels

The skills refer to five triage roles. Tidewave tasks don't have labels, so a task's role is the `Triage: <role>` line at the top of its description. A `wontfix` task is also marked `completed`.

| Label in mattpocock/skills | Label in our tracker | Meaning                                  |
| -------------------------- | -------------------- | ---------------------------------------- |
| `needs-triage`             | `needs-triage`       | Maintainer needs to evaluate this issue  |
| `needs-info`               | `needs-info`         | Waiting on reporter for more information |
| `ready-for-agent`          | `ready-for-agent`    | Fully specified, ready for an AFK agent  |
| `ready-for-human`          | `ready-for-human`    | Requires human implementation            |
| `wontfix`                  | `wontfix`            | Will not be actioned                     |

When a skill mentions a role (e.g. "apply the AFK-ready triage label"), set the `Triage:` line to the corresponding string from this table.

Edit the "Label in our tracker" column to match whatever vocabulary you actually use.
