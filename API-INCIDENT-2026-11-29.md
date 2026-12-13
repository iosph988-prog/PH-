# Incidente da API de licenças — 2026-11-29

Fonte: logs do projeto Railway `license-atelier-api`, serviço `api` e MySQL.

- `GET https://ph-api-production-afdd7f09.up.railway.app/api/health` retorna HTTP 200.
- `POST /api/license/validate` retornava HTTP 503 `service_unavailable`.
- Logs confirmam `ER_RECORD_FILE_FULL` / errno 1114: `The table 'license_events' is full`.
- O volume persistente `mysql-volume` aparece com 99% de capacidade.
- O erro ocorre ao inserir eventos de validação, sem indicar perda da tabela de keys.
- O serviço MySQL está online; a correção aplicada no código torna o registro de eventos tolerante a volume cheio, permitindo continuar a criação/validação de keys enquanto o histórico é limpo ou o volume é ampliado.
- A integração iOS foi atualizada para usar `https://ph-api-production-afdd7f09.up.railway.app` em vez do domínio Cloudflare bloqueado `keypanel-mefhz8pp.manus.space`.
