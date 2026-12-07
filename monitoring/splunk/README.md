# Splunk setup
1. Splunk > Settings > Data Inputs > HTTP Event Collector > New token `nextwatt` (index `nextwatt`, sourcetype `_json`).
2. Pass the token to Terraform: `TF_VAR_splunk_hec_token=... terraform apply` (it is stored in Key Vault / Secrets Manager).
3. Import `dashboards.spl` searches as alerts.
