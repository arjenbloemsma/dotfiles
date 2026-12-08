# PATH entries every shell needs. Sourced by .bashrc (before its interactive
# check) and .zshenv. Non-interactive ssh commands only read these files on
# some systems (Fedora yes, Omarchy no), so scripts call tools by full path.

# bun, installed by install.sh. Skills run TypeScript scripts with it.
case ":$PATH:" in *":$HOME/.bun/bin:"*) ;; *) export PATH="$HOME/.bun/bin:$PATH" ;; esac
