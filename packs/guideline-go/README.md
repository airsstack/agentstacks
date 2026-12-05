# guideline-go

The `guideline-go` pack: Go engineering rules and a Definition of Done in one skill, rendered as
`/guideline-go-guidelines`. The `core` pack's enforcement hook points the agent at it when it reads
or edits a Go file, `go.mod` or `go.work` in a project with a `go.mod` or `go.work`, and the `core`
pack's `coder` and `reviewer` agents run its Definition of Done. The pack has no hooks and no scripts.

## Install

```text
agentstacks init --tool claude --pack guideline-go
```

Add the `core` pack as well: its dispatcher is what points the agent at this skill, and its agents
are what run the Definition of Done. On its own the skill still loads on request.

## Documentation

The gate and the index of rules are in [`skills/guidelines/SKILL.md`](https://github.com/airsstack/agentstacks/blob/main/packs/guideline-go/skills/guidelines/SKILL.md);
each rule is a file under [`skills/guidelines/references/`](https://github.com/airsstack/agentstacks/tree/main/packs/guideline-go/skills/guidelines/references/).

## License

Apache-2.0. See [LICENSE](https://github.com/airsstack/agentstacks/blob/main/LICENSE).
