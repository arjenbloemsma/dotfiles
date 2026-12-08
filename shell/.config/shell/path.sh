# PATH entries every shell needs, interactive or not, so commands run over ssh
# find them too. Sourced by .bashrc (before its interactive check) and .zshenv.

# bun, installed by install.sh. Skills run TypeScript scripts with it.
case ":$PATH:" in *":$HOME/.bun/bin:"*) ;; *) export PATH="$HOME/.bun/bin:$PATH" ;; esac
