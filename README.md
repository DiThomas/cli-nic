# cli-nic

A zsh plugin that explains the flags you type. As you edit a `docker`, `kubectl`, `helm` or `mvn` command, a tooltip appears above the prompt and disappears when you press Enter. Your shell, theme and config stay as they are.

The name is a pun: **cli-nic** reads as "CLI clinic". It's a quick check-up for your command line, and you get a diagnosis before you hit Enter.

```
▸ --rm: Automatically remove the container when it exits │ -p: Publish a port: host:container
❯ docker run --rm -p 8080:8080 my-image:dev
```

Built-in tools: `docker` (also `podman`, `docker compose`), `kubectl` (also `k`), `helm`, `mvn` (also `mvnw`, `mvnd`). You can add your own.

## Requirements

- zsh 5.3 or newer (macOS ships 5.9)
- Optional: [oh-my-zsh](https://ohmyz.sh). It also works with plain zsh.

## Install

With oh-my-zsh:

```zsh
git clone https://github.com/<your-user>/cli-nic ~/.oh-my-zsh/custom/plugins/cli-nic
```

Add `cli-nic` to the plugins in `~/.zshrc`, before `source $ZSH/oh-my-zsh.sh`:

```zsh
plugins=(git cli-nic)
```

Without oh-my-zsh, clone anywhere and add this to `~/.zshrc`:

```zsh
source /path/to/cli-nic/cli-nic.plugin.zsh
```

Restart the shell (`exec zsh`) and check it:

```zsh
nic-explain docker run --rm -p 8080:8080 my-image:dev
```

To try it without touching your config:

```zsh
d=$(mktemp -d)
echo 'PROMPT="%% "; source /path/to/cli-nic/cli-nic.plugin.zsh' > $d/.zshrc
ZDOTDIR=$d zsh -i
```

To uninstall, remove the plugin from `~/.zshrc` and delete the folder.

## Use

Type a supported command. The tooltip updates as you type.

| You type | What you get |
| --- | --- |
| `docker run --rm -p 8080:8080 img` | Every known flag explained. |
| `docker run -it img` | Bundled short flags are split: `-i` and `-t`. |
| `docker run -rm img` | A hint that `-rm` is not a flag and you probably meant `--rm`. |
| `k -n prod get pods -o wide` | Flags explained for the `get` subcommand. |
| `mvn clean install -DskipTests` | Phases and flags explained. |

Flags are explained per subcommand, because `-f` means different things in `docker logs` and `kubectl apply`. Arguments after the image in `docker run IMAGE ...`, and after `--`, are not explained. They belong to the command inside the container.

| Command | Does |
| --- | --- |
| `nic-explain <command line>` | Print the explanation as text. |
| `nic-toggle` | Turn the tooltip on or off. |
| `nic-reload` | Reload the data files after you add or edit one. |

### Settings

Set these in `~/.zshrc`, or at any time in a running shell:

```zsh
NIC_ENABLED=1                       # 0 = off
NIC_STYLE=above                     # above = line above the prompt, message = below the command line
NIC_MODE=all                        # all = every flag, cursor = only the last flag before the cursor
NIC_COLOR=179                       # 256-colour code for descriptions
NIC_FLAG_COLOR=81                   # 256-colour code for flag names
NIC_PREFIX='▸ '                     # text before the tooltip
NIC_EXTRA_DIR=~/.config/cli-nic     # your own data files
```

## Add your own tool or flags

Each tool is one file named `<tool>.nic`. Put your own in `~/.config/cli-nic/`; the built-in ones in `data/` are loaded first, so yours add to them and win on conflicts.

Example: `~/.config/cli-nic/terraform.nic`

```
@subcommands
@alias terraform tf

*|-chdir=,-help|Switch to this directory first
apply,plan|-var=|Set a variable (-var key=value)
apply,plan|-var-file=|Load variables from a file
apply,plan|-target=|Limit the operation to this resource
apply|-auto-approve|Apply without asking for confirmation
plan|-out=|Save the plan to a file
```

Then run `nic-reload` (new terminals pick it up on their own) and check:

```zsh
nic-explain terraform apply -auto-approve -var env=prod
```

Format: `scope[,scope]|flag[,flag]|description`

- `scope`: a subcommand (`run`, or `compose up` for two levels). `*` applies everywhere.
- `flag`: end it with `=` if it takes a value (`-p=,--publish=`), so the value is not mistaken for a subcommand or argument. A word without a dash explains a positional word (`clean` in `mvn.nic`).
- Lines starting with `#` are comments.

Directives, one per line at the top of the file:

| Directive | Meaning |
| --- | --- |
| `@subcommands` | The tool has subcommands (`docker run`). Leave it out for tools like `mvn`. |
| `@nested compose image` | These subcommands have a second level (`docker compose up`). |
| `@stop run exec` | After the first argument of these subcommands, stop explaining flags. |
| `@alias docker podman` | Other command names (or your shell aliases) that use this file. |

To change a built-in explanation or flag, create a file with the same name in the extra folder, for example `~/.config/cli-nic/docker.nic`.

## Troubleshooting

- **No tooltip.** Run `nic-explain docker run --rm img`. If it prints an explanation, the plugin works and the prompt is the problem. Try `NIC_STYLE=message`. If you get "no data", the plugin isn't loaded.
- **Flags after one particular flag are not explained.** The flag is unknown to the plugin, so its value looks like an argument. Add it with a trailing `=`.
- **A description is wrong or missing.** The built-in text is a short summary, not full documentation. Fix it in your extra folder, or open a pull request.

## Layout

```
cli-nic.plugin.zsh   the plugin
data/*.nic           explanations, one file per tool
```

## License

MIT
