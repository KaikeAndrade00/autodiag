import json
import grpc

SERVICE_CONFIG = json.dumps({
    "methodConfig": [{
        "name": [{}],
        "retryPolicy": {
            "maxAttempts": 4,
            "initialBackoff": "0.2s",
            "maxBackoff": "2s",
            "backoffMultiplier": 2.0,
            "retryableStatusCodes": ["UNAVAILABLE", "DEADLINE_EXCEEDED"]
        }
    }]
})

def criar_canal_grpc(target: str) -> grpc.Channel:
    clean = target.replace("https://", "").replace("http://", "").rstrip("/")
    opts = [("grpc.service_config", SERVICE_CONFIG)]
    if ".run.app" in clean:
        if ":" not in clean:
            clean = f"{clean}:443"
        return grpc.secure_channel(clean, grpc.ssl_channel_credentials(), options=opts)
    return grpc.insecure_channel(clean, options=opts)
