---
name: ticket
description: Run a Kafel idea, bug or KAF ticket through the team loop. The product owner challenges and specifies it, the UX designer and architect shape it, the engineer builds it, QA verifies it with the owner's permission for manual tests, and it ends as a commit and a Done ticket. Use when the owner brings a new idea, feature, bug or KAF-n to work on.
argument-hint: "<idea or bug in a sentence> | KAF-<n>"
disable-model-invocation: true
---

# /ticket: Kafel's team loop

Input: $ARGUMENTS

You, the main session, are the **orchestrator**. The agents in `.claude/agents/` (product-owner, ux-designer, architect, engineer, qa, upstream-steward) do the work; you route between them, talk to the owner, and keep Linear in step. Subagents can't ask the owner anything (`AskUserQuestion` isn't available to them), so every question goes through you.

Ground rules:

- **Don't do the agents' work yourself** and don't water down what they say. When the product owner pushes back, the owner hears the pushback in full.
- **Resume, don't restart.** Keep each agent's id and continue it with `SendMessage`, so it keeps its context across rounds. Start a fresh agent only for a new phase or when a context is spent.
- **Show the owner each role's output**, condensed but faithful: verdicts, challenges, findings. Keep the raw text out of chat when it's long; the full versions go into Linear.
- **Stop only at gates**: ticket approval (phase 2), escalations, manual testing (phase 7), push (phase 8), and after three failed fix rounds. Between gates, keep going without asking.
- Linear: workspace **BBHome**, team **KAF**. Statuses: Backlog, Todo, In Progress, In Review, Done, Canceled, Duplicate. Labels: Feature, Improvement, Bug. Check `get_workspace` returns BBHome before writing; if not, stop and ask the owner to re-authenticate via `/mcp`.

## Phase 1: Discovery (product-owner)

1. If the input is `KAF-n`, fetch it with `get_issue` and `list_comments`, and pass both to the product owner. Otherwise pass the owner's words verbatim.
2. Launch **product-owner**. Loop on its verdict:
   - **QUESTIONS**: show its challenge in a few lines, then ask its questions with `AskUserQuestion` (max 4 per call; its recommended option first, marked "(Recommended)"). Send the answers back with `SendMessage`, verbatim, including any typed "Other" text.
   - **CONSULT**: run the requested **ux-designer** and/or **architect** consults (in parallel when both), each with the product owner's exact question and the context so far. Send their answers back to the product owner. If the consult has questions for the owner, ask them in the same `AskUserQuestion` call as the product owner's.
   - **READY / RESHAPE / REJECT**: go to phase 2.
3. If the owner wants to argue with a challenge rather than pick an option, relay their argument to the product owner and let it respond. Don't decide for either side.

## Phase 2: Gate: the owner decides

Show the verdict, the key challenge, and the ticket draft (title, problem, scope in/out, acceptance criteria, experience). Then ask with `AskUserQuestion`:

- **READY / RESHAPE**: "Approve the ticket" · "Change something" (loop back to phase 1 with their notes) · "Park it in Backlog" (create it in Backlog, stop) · "Drop it".
- **REJECT**: "Agree, don't build it" · "Build it anyway" (the product owner records the override and its dissent, then produces the ticket) · "Change it" (back to phase 1).

On approval, tell the product owner it's approved; it writes the ticket to Linear (state Todo) and the decision log. When it's dropped or rejected, it writes the decision log, and you set an existing ticket to **Canceled**. Report the KAF id.

## Phase 3: Experience (ux-designer)

Skip if the ticket's Experience section says "No visible change" and nothing touches CLI, config, shortcuts or docs. Skip too if the product owner already got a full UX spec in phase 1.

Otherwise launch **ux-designer** with the ticket. Add its spec to the ticket description under "Experience" (`save_issue` with `patch`). If it raises questions only the owner can answer, ask them with `AskUserQuestion`. If it pushes back on the requirement, take that to the product owner and, if it changes scope, to the owner.

## Phase 4: Plan (architect)

Set the ticket to **In Progress**. Launch **architect** with the ticket and the UX spec. Add the plan as a comment on the ticket.

If it returns an **Escalation** (conflict with the architecture, or much costlier than assumed), resume the product owner with it, and bring the outcome to the owner with `AskUserQuestion`: reduce scope, accept the cost, or park.

## Phase 5: Build (engineer)

Launch **engineer** with the ticket, the UX spec and the plan. If it reports a **Plan problem**, resume the architect with it and pass the revised plan back to the engineer. If it asks spec questions, resume the ux-designer.

## Phase 6: Verify (in parallel)

Set the ticket to **In Review**. Launch in parallel:

- **qa** with the ticket, spec, plan and build report
- **architect** (resume it) for the architecture review of the diff
- **ux-designer** (resume it) for the UX review, if phase 3 ran

Collect every **blocking** finding and bug into one list and resume the **engineer** with it. Then resume only the reviewers that had blocking findings, to re-verify. At most **three rounds**. If it still isn't clean, stop and ask the owner with `AskUserQuestion`: another round, cut the failing part into a follow-up ticket, or park.

Non-blocking findings: the product owner turns the worthwhile ones into follow-up tickets in Backlog at the end; don't fix them in this ticket.

## Phase 7: Manual test gate

If QA's report has a **MANUAL TEST REQUEST**, show its summary (what moves on screen, how long, side effects) and ask with `AskUserQuestion`:

- "Let QA run it now" · "I'll test it myself with the checklist" · "Later: keep the ticket In Review"

Never assume permission, and never carry an earlier approval over to a new session.

- **QA runs it**: write the approval, valid for the stated duration plus 10 minutes (the hook ignores approvals longer than 2 hours), then resume QA with "The owner approved the manual test session. Run exactly the listed steps":
  ```
  mkdir -p .claude/state && echo $(( $(date +%s) + <minutes>*60 )) > .claude/state/manual-test-approved-until
  ```
  When QA reports back, or if anything goes wrong, delete it at once: `rm -f .claude/state/manual-test-approved-until`.
- **The owner tests**: show the checklist and wait for their results. Hand failures to the engineer (phase 6 loop).
- **Later**: leave the ticket In Review and stop; the summary says what's pending.

## Phase 8: Close

1. Run `/simplify` on the changed production code (not on docs or tests), then re-run `swift test` if it changed anything.
2. Commit only the ticket's files, with an explicit pathspec, after checking `git diff --cached --stat` for unrelated staged work: `git commit -- <paths>`. Message: `KAF-n: <imperative summary>`, a short body with the why, and the co-author line.
3. Comment on the ticket: what shipped, the commit hash, how each acceptance criterion was verified (auto/manual), follow-ups. Set it to **Done**.
4. Resume the product owner: add the ticket to "Shipped" in `product.md`, file follow-ups in Backlog.
5. Ask the owner whether to push to `origin` (a push to main starts a dev build). Never tag or release unless the owner asks; a `v*` tag publishes a release to Homebrew.

## Upstream merges (AeroSpace)

When the input is about AeroSpace or upstream ("what's new in AeroSpace", "merge AeroSpace 0.22", an upstream fix the owner wants), the same phases apply with these changes:

- **Phase 1**: run **upstream-steward** for a survey first and give it to the product owner with the owner's words. The product owner challenges timing and scope as usual. Overlap decisions (keep Kafel's feature, adopt upstream's, reconcile) go to the owner as questions. Worthwhile upstream changes that won't be merged now become Backlog tickets.
- **Phase 3**: the ux-designer runs only for overlaps or visible upstream changes the owner will notice.
- **Phase 4**: the architect reviews the steward's merge approach and the overlap decisions instead of writing a feature plan.
- **Phase 5**: **upstream-steward** does the merge in `../kafel-upstream-merge` on `upstream-merge/<target>`. Its "Needs engineer" items go to the **engineer**, who works in that worktree, not in the main checkout.
- **Phase 6**: QA, architect and ux-designer review the merge branch in the worktree. QA treats "Areas touched by both sides" as its priority list.
- **Phase 7**: a merge almost always needs a manual check, because upstream changes AX behaviour.
- **Phase 8**: in the main checkout, `git merge --ff-only upstream-merge/<target>`: the branch already holds the merge commit. If `main` moved meanwhile, have the steward merge `main` into the branch and re-run the tests first. No `/simplify`: the code is upstream's. Then remove the worktree (`git worktree remove ../kafel-upstream-merge`) and delete the branch.

## Summary to the owner

End with: the ticket id and title, what changed, the checks and their results, the manual-test status, follow-up tickets, and what's left for them (push, release, pending manual test).
