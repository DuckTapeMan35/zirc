# zirc

An IRC client for the M5Stack Cardputer, written in Zig with a little C.

![zirc on the Cardputer's screen](screenshots.png)

- Connects over TLS, and reconnects by itself
- Shows [norg](https://github.com/nvim-neorg/norg-specs) markup, and code
  blocks with syntax highlighting
- Floating lists for Wi-Fi networks, servers, channels and users
- Lets you trust a server's own certificate by its fingerprint

It's for the original Cardputer, not the Adv.

## Install

You need [Nix](https://nixos.org) and
[Launcher](https://github.com/bmorcelli/Launcher) on the Cardputer. Plug it in,
then:

```sh
nix develop
bash tools/install.sh
```

The first time, open Launcher on the Cardputer yourself. After that, the script
does it.

## Commands

| Command                                 |                                        |
| --------------------------------------- | -------------------------------------- |
| `/wifi [name]`                          | Join a Wi-Fi network                   |
| `/nick [name]`                          | Show or change your nick               |
| `/servers`                              | Pick, add, edit or remove servers      |
| `/add_server name address [port] [tls]` | Add or change a server                 |
| `/remove_server name`                   | Remove a server                        |
| `/connect [name]`, `/disconnect`        | Connect or disconnect                  |
| `/trust`                                | Look at a certificate that was refused |
| `/channels [part of a name]`            | List the server's channels             |
| `/users [#channel]`                     | List the users in a channel            |
| `/join #channel`, `/part`               | Join or leave a channel                |
| `/msg nick text`                        | Send a private message                 |

For a code block, send `@code language`, then the code line by line, then `@end`.

## Licence

GPL-3.0. The font is [Spleen](https://github.com/fcambus/spleen) (BSD
2-Clause), and `tools/serial_flasher.py` comes from Launcher (MIT). Their
licences are in `licenses/`.
