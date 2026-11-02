# Issue tracker: Tidewave task board

Issues and specs for this repo live as tasks on the Tidewave task board named **"mam"**.

- Board id: `tw--44hdrxjm5rlh6rjhbl5qn5n66neimcba`
- Storage: `~/.claude/tasks/tw--44hdrxjm5rlh6rjhbl5qn5n66neimcba/<id>.json` (one JSON file per task; archived tasks go to `_archived/`). The registry file `~/.claude/tasks/tw--44hdrxjm5rlh6rjhbl5qn5n66neimcba.tidewave.json` maps the id to the name "mam".
- Always go through the `tidewave-ide` MCP task tools (`task_create`, `task_get`, `task_list`, `task_update`). Never hand-edit the JSON files. Tasks live outside the git repo, so they are not committed.
- If the session isn't attached to the "mam" board, stop and ask the user. Never create tasks on another board.

## Task shape

A task has `id`, `subject`, `description`, `status` (`pending` → `in_progress` → `completed`, or `deleted`), `blocks` and `blockedBy`. There are no labels, assignees or comment threads, so this repo uses these conventions inside the `description`:

```
Triage: <role>            ← first line; see triage-labels.md
Type: <type>              ← optional; wayfinder ticket type
Part of: #<id>            ← optional; parent/map task

<body>

## Comments
- <YYYY-MM-DD>: <comment>
```

## Conventions

- **Create a task**: `task_create(subject, description)`. Subjects are short imperative titles. All tasks start as `pending`.
- **Read a task**: `task_get(taskId)`, which returns the full description plus `blocks`/`blockedBy`.
- **List tasks**: `task_list`, which returns id, subject, status, owner and open `blockedBy`. To filter by triage role, `task_get` each candidate and read its `Triage:` line.
- **Blocking (required)**: whenever tasks depend on each other, create them all first, then link them with `task_update(taskId: <child>, blockedBy: ["<blocker>", ...])`. The native `blockedBy` field is the only real dependency link, so never record dependencies only in prose. Create blockers before the tasks they block, so ids follow the order the work should happen in. A task is startable when its `blockedBy` list (open blockers only) is empty.
- **Sub-tasks / parent**: there's no native parent link. Put `Part of: #<parent-id>` near the top of the child's description, and list the children in the parent's description.
- **Comment on a task**: `task_get`, then `task_update` with the description plus a new dated bullet under `## Comments`. Never rewrite earlier content when adding a comment.
- **Change triage role**: `task_update` the description, replacing the `Triage:` line.
- **Close**: add the explanation as a comment, then `task_update(status: "completed")`. For `wontfix`, set `Triage: wontfix`, add a comment explaining why, and mark it `completed`. Use `deleted` only for tasks created by mistake.

## When a skill says "publish to the issue tracker"

Create a task on the "mam" board with `task_create`, then set `blockedBy` for any dependencies.

## When a skill says "fetch the relevant ticket"

`task_get` with the task id. The user will usually give the id as `#<id>` or as a plain number.

## Wayfinding operations

Used by `/wayfinder`. The **map** is a single task, and each ticket is a **child** task.

- **Map**: a task whose description starts with `Type: map` and holds the Notes / Decisions-so-far / Fog body. It lists its children as `#<id>` references.
- **Child ticket**: a task with `Part of: #<map-id>` and `Type: <research|prototype|grilling|task>` at the top, and the question in the body.
- **Blocking**: native `blockedBy` via `task_update` (see **Blocking** above).
- **Frontier query**: `task_list`, keep the map's children that are `pending`, have no open `blockedBy` and have no owner. The lowest id wins.
- **Claim**: `task_update(status: "in_progress")`. This must be the session's first write.
- **Resolve**: append the answer under an `## Answer` heading in the description, set `status: "completed"`, then add a context pointer (gist + `#<id>`) to the map's Decisions-so-far.
