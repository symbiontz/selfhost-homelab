import os

def required(name):
    value = os.environ.get(name)
    if not value:
        raise ValueError(f"{name} must be set in .env or the service inventory")
    return value
