# Third-party software: averato_install

The installer itself is a POSIX shell script and a Docker Compose file, with no packages of its own. It runs:

| Name | Version | Licence | Used | Copyleft? |
|---|---|---|---|---|
| æternity node (aeternity/aeternity) | v7.3.0 | ISC | the development chain | no |
| Sophia compiler (aeternity/aesophia_http) | v8.0.0 | ISC | compiling the contracts | no |
| PostgreSQL (postgres) | 16 | PostgreSQL Licence | the Ledger's database | no |
| Docker, Docker Compose | — | Apache-2.0 | running everything | no |

The Averato images it builds list their own dependencies in their repositories.
