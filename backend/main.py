import math
import os

from fastapi import FastAPI, Request
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from routes.orchestration_routes import router as orchestration_router
from routes.feedback_routes import router as feedback_router
from routes.booking_routes import router as booking_router
from routes.customer_routes import router as customer_router
from routes.auth_routes import router as auth_router

app = FastAPI(title="ServisAI Agent Backend")


def _json_safe(value):
    """Replace NaN / Infinity (not valid JSON) with None."""
    if isinstance(value, float) and not math.isfinite(value):
        return None
    if isinstance(value, dict):
        return {k: _json_safe(v) for k, v in value.items()}
    if isinstance(value, list):
        return [_json_safe(v) for v in value]
    return value


@app.exception_handler(RequestValidationError)
async def request_validation_error(request: Request, exc: RequestValidationError):
    # Same 422 body as FastAPI's default, but a rejected NaN / Infinity input (e.g. a GPS
    # coordinate) cannot be echoed as JSON and would otherwise turn the 422 into a 500.
    return JSONResponse(status_code=422, content={"detail": _json_safe(jsonable_encoder(exc.errors()))})

# CORS: explicit origins from CORS_ALLOW_ORIGINS (comma-separated),
# otherwise allow only local dev origins (any port on localhost/127.0.0.1).
_cors_origins = [
    o.strip()
    for o in os.getenv("CORS_ALLOW_ORIGINS", "").split(",")
    if o.strip()
]

if _cors_origins:
    app.add_middleware(
        CORSMiddleware,
        allow_origins=_cors_origins,
        # Never combine a wildcard origin with credentials.
        allow_credentials="*" not in _cors_origins,
        allow_methods=["*"],
        allow_headers=["*"],
    )
else:
    app.add_middleware(
        CORSMiddleware,
        allow_origin_regex=r"^http://(localhost|127\.0\.0\.1)(:\d+)?$",
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )


@app.get("/api/health")
def health():
    return {"status": "ok"}


app.include_router(orchestration_router)
app.include_router(feedback_router)
app.include_router(booking_router)
app.include_router(customer_router)
app.include_router(auth_router)
