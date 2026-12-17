# TB321FU Arch Linux ARM image

- Before changing anything here, and before any push, use the `tb321fu-verify` skill
  (.claude/skills/tb321fu-verify/SKILL.md): check what ALARM ships
  (scripts/tools/alarm-pkg.sh), run `bash scripts/check.sh`, read CI results yourself.
- GitHub: only the Gervasio1111 account, through
  `GH_TOKEN=$(gh auth token -u Gervasio1111)`. Never the PC's active gh account,
  never the global git config (this repo has its own user and credential helper).
- The user writes in European Portuguese; answer in Portuguese.
