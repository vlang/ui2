# `ui2.commands`

Opt-in command registry and palette search (`import ui2.commands`) with no imports and no global state. It decides which commands apply and in what order; it draws nothing and runs nothing.

## Usage

```v
import ui2.commands

mut reg := commands.new_registry()
reg.register(commands.CommandSpec{ id: 'file.save', title: 'Save File', when_all: ['editor'] })!
reg.register(commands.CommandSpec{ id: 'app.quit', title: 'Exit', keywords: ['quit'] })!
reg.record_use('file.save', 1000)!
hits := reg.search('sf', ['editor'], false, 10)!
assert hits[0].command.id == 'file.save'
assert hits[0].title_spans.map(it.start) == [0, 5] // S and F
```

## Semantics

- **Context**: a command applies when every `when_all` tag is in `active_context` and no `when_not` tag is. Tags are case-sensitive. `include_disabled` adds disabled commands to `search` but never bypasses the context.
- **Matching**: the query's characters must appear in order in the title, category, id or one keyword. ASCII case and all white space are ignored.
- **Ranking**: exact title, title prefix, title word start, exact other field, other prefix, other word start, loose title match, loose other match. A word starts after white space, `-`, `_`, `/`, `:` or `.`. Loose matches score higher with consecutive characters and word starts.
- **Order**: score, then most recent use, then id. A blank query lists every command that applies by most recent use, then title, then id.
- **Spans**: `title_spans` are byte ranges, end excluded, and are set whenever the title matches. `PickerRange` in `ui` counts runes instead.
- **Time**: `record_use` takes logical milliseconds from 0 that never go backward across the registry. `last_used_ms` is -1 before the first use.
- **Safety**: invalid UTF-8, control characters, line breaks and values over the `max_*` limits are errors that leave the registry unchanged and do not repeat the input. Ids and tags refuse white space, titles and keywords cannot be blank, and a tag cannot be in both `when_all` and `when_not`. `unregister` and `is_available` return `false` for a valid id that is not registered. `Registry{}` and a `Registry` decoded from JSON fail closed, and value copies are independent.
