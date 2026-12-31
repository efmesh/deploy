# DNS plan (records listed only: none has been created)

Zone: `efmesh.com`. `<V4>` and `<V6>` are the VPS's IPv4 and IPv6: on OVH the VPS's own dedicated addresses, on the Vultr
alternative the Reserved IPv4 (docs/PROVIDERS.md).
**Before anything:** confirm where the efmesh.com zone is hosted today. The plan assumes Cloudflare. If it is
not, the Cloudflare Access option below needs the zone moved there (a full setup) first; basic auth does not.

| Name | Type | Value | Proxy | TTL | Why |
|---|---|---|---|---|---|
| `mqtt.efmesh.com` | A | `<V4>` | **DNS only** (grey) | 300 | gateways: TLS 8883 (public efgw) and 8884 (camps). MQTT is not HTTP, so it must never be proxied |
| `mqtt.efmesh.com` | AAAA | `<V6>` | DNS only | 300 | IPv6 gateways (nftables bans v6 per /64) |
| `camp-mqtt.efmesh.com` | A | `<V4>` | DNS only | 300 | camp fallback on 443. haproxy routes by this exact SNI; the cert carries it as a SAN |
| `camp-mqtt.efmesh.com` | AAAA | `<V6>` | DNS only | 300 | |
| `s.efmesh.com` | CNAME | `<tunnel-id>.cfargotunnel.com` | **Proxied** (orange) | auto | Sonoran, owner only. Created by adding the public hostname to the tunnel (Zero Trust > Networks > Tunnels), not by hand. Service: `http://127.0.0.1:8000` |
| `efmesh.com`, `www.efmesh.com` | (unchanged) | GitHub Pages, as today | as today | as today | the public site stays on GitHub Pages (`CNAME` = efmesh.com in efmesh-site). Nothing about it moves to the VPS |
| `efmesh.com` | CAA (optional) | `0 issue "letsencrypt.org"` | | 3600 | only Let's Encrypt may issue. GitHub Pages also uses Let's Encrypt. If the zone is on Cloudflare with proxied names, Cloudflare adds its own CAA entries automatically. Check that `s.efmesh.com` still gets an edge certificate |

Notes:
- Use the **hostnames, never the IP**, in gateway configs. The SNI picks the camp route on 443, and the cert is
  checked by name.
- OVH (one box all year): the VPS's dedicated IPv4 stays while the VPS exists (a reinstall is believed to keep it:
  verify). A replacement VPS has new addresses: change the A and AAAA records (docs/PROVIDERS.md step 5).
  Publish the AAAA records only once IPv6 works on the box (PROVIDERS step 6).
- Vultr alternative: a **reserved IPv4** keeps `<V4>` the same if the box is rebuilt, so gateway configs and DNS
  don't change mid-season.
- `efmesh-cert issue` refuses to run until `mqtt` and `camp-mqtt` resolve to this box, AAAA included (Let's
  Encrypt validates over IPv6 when an AAAA exists). Create the A/AAAA records first, wait one TTL, then issue.
- A Vultr **box move** (RUNBOOK 13, off-season <-> festival) keeps the A records (the Reserved IPv4 moves) but the
  IPv6 is the instance's own: change both AAAA records to the new box, or delete them during the move.
- The organiser pages (efmesh-pages `site/organiser/`: stage heat and crowd flow) get **no record yet**. The plan
  is `org.efmesh.com`: a second public hostname on the same tunnel and a second Access application, written up in
  `docs/ORGANISER.md` (not created; who is on its policy is the owner's call). They must never be on the public site.
- Teardown deletes the `mqtt`, `camp-mqtt` and `s` records (RUNBOOK "After the festival").

## s.efmesh.com: Cloudflare Access or basic auth? Recommendation: **Cloudflare Access**

| | Cloudflare Tunnel + Access (recommended) | Basic auth on the VPS |
|---|---|---|
| Inbound port for Sonoran | **none**: cloudflared dials out | 443 through haproxy to nginx (auth) to Sonoran |
| Who can try to log in | the owner's email, one-time PIN (or Google/GitHub IdP); everyone else stops at Cloudflare | anyone on the internet, and a password can be brute-forced or phished |
| Sonoran exposure | Sonoran has **no auth of its own**; with Access it is never reachable unauthenticated | Sonoran sits behind one shared password |
| Secrets to manage | one tunnel token (file) | an htpasswd hash; the password lives with the owner |
| Cost | free (Zero Trust free plan, up to 50 users) | free |
| Trade-offs | needs the zone on Cloudflare, and Cloudflare terminates TLS and sees dashboard traffic (it is the owner's own view, not attendees') | more moving parts on our box (nginx auth, a cert for `s.`) and a login page on the internet |

Access policy: one application `s.efmesh.com`, action Allow, include `emails: <the owner's address>`, session 24 h,
one-time PIN login. No bypass rules, no service tokens.

Basic auth fallback (if the owner says no to Cloudflare):
- add `s.efmesh.com` A/AAAA (DNS only) and its SAN to the cert (`EFMESH_CERT_NAMES`);
- route that SNI in haproxy to an nginx `auth_basic` server that proxies to `127.0.0.1:8000`;
- set the `COMPOSE_PROFILES` line in stack.env without `access`.
