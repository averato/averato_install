# averato_install

One script that installs the **Averato payment system** on one machine with Docker, and checks that every part answers.

```sh
git clone https://github.com/averato/averato_install && cd averato_install
./install.sh            # install, or resume an installation that stopped
./install.sh status     # the parts and the Ledger's status
./install.sh down       # stop (the database, the chain's data and the state stay)
```

What it installs, in order:

1. **The sources:** averato_ledger, averato_gateway and averato_contracts (and the parts you choose) from
   github.com/averato, **at the commits this installer was tested with** (all of them together, last on 24 Dec 2026),
   so every installation is the same. Its CI installs everything from GitHub on every change and every Monday. Override
   with `REF_LEDGER`, `REF_GATEWAY`, `REF_CONTRACTS`, `REF_ENERGY`, `REF_POS`, `REF_SUPPORT`, `REF_MESSENGER` (a
   commit or a branch, e.g. `main`). With `--src DIR`, it uses checkouts you already have.
2. **The images:** the gateway (with the contracts' sources) and the Ledger (with averato_pq's NIF, built from source).
3. **The secrets:** the database password, the token secret and the gateway's token, generated once into
   `state/secrets.env` (0600) and never printed.
4. **A development chain:** an æternity node in development mode with throwaway test accounts (`state/devnet/`), and
   the Sophia compiler.
5. **The contracts,** deployed once by the gateway's deployment tool into `state/gateway/` (0700). The system keys
   never leave that folder.
6. **The gateway and the Ledger with PostgreSQL.** Then it waits for the Ledger's status page and shows every part.

Running it again resumes. A finished deployment is never repeated, and the chain and the database keep their data.

## Settings

| Variable | Default | |
|---|---|---|
| `AVERATO_STATE` | `./state` | where secrets, keys and the chain's configuration live |
| `AVERATO_PROJECT` | `averato` | the Docker Compose project name |
| `LEDGER_PORT` | `8783` | the Ledger's API on 127.0.0.1 |
| `AVERATO_NETWORK` | — | an existing Docker network to join, for hosts where Docker cannot make new ones |
| `AVER_NODE_URL`, `AVER_FUNDER_KEY` | — | your own chain instead of the development one, and a funded key on it |

## Not for real money as it is

This installs a **test or development** system: one machine, a development chain, a single admin key. A production
system needs:
- its own chain (an æternity hyperchain with its validators);
- the admin as a multisig whose keys are held by named people (`AVER_ADMIN_MODE=multisig`);
- backups, monitoring and TLS in front;
- the security review the repositories describe.

## Optional parts

```sh
./install.sh --with energy,pos,support,messenger
```

| Part | What it adds | Where |
|---|---|---|
| `energy` | the meter service (simulated meters that sign every hour), the producer's dashboard, the energy desk for producers and traders | dashboard `127.0.0.1:8802` (password in `state/energy/dashboard.password`), desk `127.0.0.1:8803` |
| `pos` | a demo shop (its owner's wallet, the company) and its till, with a merchant key made for it | `127.0.0.1:8795`; the shop in `state/pos/shop.json` (0600) |
| `support` | the support bridge between the Ledger's support queue and an eAgent instance of your own | needs `EAGENT_URL` and `EAGENT_TOKEN_FILE`; skipped without them |
| `messenger` | the Averato Messenger: the phone app and its server, signing in against this Ledger | `127.0.0.1:8103`, in a browser on this machine (no map files needed). The map's Radiation layer appears only where a [radiation monitor](https://github.com/quanterall/radiation_monitor) answers at `/radmon/`; this installation does not add one |

The ports can be changed with `DASHBOARD_PORT`, `DESK_PORT`, `POS_PORT` and `MESSENGER_PORT`.

Licence: Apache-2.0 (LICENSE, NOTICE). Security: SECURITY.md. Contributing: CONTRIBUTING.md. Contact: contact@averato.com.
