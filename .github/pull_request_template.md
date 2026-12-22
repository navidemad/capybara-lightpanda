## Summary

<!-- What changed and why. Link any upstream Lightpanda issue/PR if relevant. -->

## Checklist

- [ ] `bundle exec rubocop` passes
- [ ] `bundle exec rake test:incremental` passes locally
- [ ] If driver behavior changed, `bundle exec rake spec:shared:parallel` passes locally (PR CI doesn't run the Capybara shared battery)
- [ ] If behavior against Lightpanda changed, `.agents/rules/lightpanda-io.md` (constraints / CDP tables) is updated
- [ ] If a workaround was added or removed, `.agents/rules/driver-invariants.md` reflects it
- [ ] If a peer-gem pattern was adopted or diverged from, `.agents/rules/ruby-cdp-peers.md` is updated

<!-- CI skips changes that only touch Markdown files or docs/ (paths-ignore in ci.yml). -->
