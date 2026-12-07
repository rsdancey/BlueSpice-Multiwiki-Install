# Proxy crawler containment

Live copies of the bluespice-proxy config added after the 2026-12-07
smashup-rulebook outage. The proxy reads these from `/bluespice/proxy`, which is
not in this repo, so the files here are the reviewable copy — edit here, then
copy across and reload:

    sudo cp 02-bot-rate-limit.conf /bluespice/proxy/conf.d/
    sudo cp wiki-common.conf       /bluespice/proxy/vhost.d/
    sudo cp vhost-default          /bluespice/proxy/vhost.d/default
    docker exec bluespice-proxy nginx -t && docker exec bluespice-proxy nginx -s reload

| file | installed as | context |
| --- | --- | --- |
| `02-bot-rate-limit.conf` | `conf.d/02-bot-rate-limit.conf` | http — maps, rate limit zones |
| `wiki-common.conf` | `vhost.d/wiki-common.conf` | server — 403 rules, robots.txt |
| `vhost-default` | `vhost.d/default` | server — includes wiki-common.conf |

`vhost.d/default` only applies to a vhost with no file of its own, so a
host-specific file must include `wiki-common.conf` itself.
`vhost.d/smashup-rulebook.alderac.com` does exactly that and nothing else.

Note that nginx-proxy regenerates `conf.d/default.conf` from Docker events, so a
new `vhost.d` file is not picked up until a container changes or the proxy
restarts.
