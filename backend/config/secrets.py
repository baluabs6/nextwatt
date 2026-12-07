import os
from functools import lru_cache


@lru_cache(maxsize=1)
def _client():
    vault = os.getenv("AZURE_KEY_VAULT_URL")
    if not vault:
        return None
    from azure.identity import DefaultAzureCredential
    from azure.keyvault.secrets import SecretClient
    return SecretClient(vault_url=vault, credential=DefaultAzureCredential())


@lru_cache(maxsize=None)
def get_secret(name, default=None):
    client = _client()
    if client:
        try:
            return client.get_secret(name.lower().replace("_", "-")).value
        except Exception:
            pass
    return os.getenv(name, default)
