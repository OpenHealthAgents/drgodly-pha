"""DrGodly BFF FastAPI entrypoint."""
from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.clients.fhir_client import fhir_client
from app.clients.filenest_client import filenest_client
from app.clients.hms_client import hms_client
from app.clients.iam_client import iam_client
from app.config import settings
from app.db import init_db
from app.routers import v1_router


@asynccontextmanager
async def lifespan(_: FastAPI):
    await init_db()
    yield


app = FastAPI(
    title="DrGodly Backend",
    version="0.1.0",
    description="DrGodly Personal Health Assistant backend orchestrating refer/bezs-iam, refer/fhir-server, refer/bezs-filenest, and refer/bezs-hms.",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(v1_router)


@app.get("/")
async def root() -> dict:
    return {
        "service": "DrGodly Backend",
        "status": "ok",
        "docs": "/docs",
        "health": "/health",
        "api_prefix": "/v1",
    }


@app.get("/health")
async def health() -> dict:
    bezs_iam, fhir_server, bezs_filenest, bezs_hms = await asyncio.gather(
        iam_client.health(),
        fhir_client.health(),
        filenest_client.health(),
        hms_client.health(),
    )
    return {
        "status": "ok",
        "service": "drgodly-server",
        "upstreams": {
            "bezs_iam": bezs_iam,
            "fhir_server": fhir_server,
            "bezs_filenest": bezs_filenest,
            "bezs_hms": bezs_hms,
        },
    }
