"""FastAPI entrypoint for cb-edge-conjecture-agent (CB-PLAN-MULTI-LEVEL-CONJECTURE-PILOT-074).

Provides typed Pydantic validation and OpenAPI docs on top of the core
privacy-preserving two-stage evaluator in agent.py.

Run:
    uvicorn fastapi_app:app --host 0.0.0.0 --port 8090
"""

from __future__ import annotations

from typing import Any, Literal, Optional

from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

from agent import HOSPITAL_ID, MEDVFS_DATA_DIR, MIN_COHORT_K, evaluate_conjecture


class ConjectureSpecRequest(BaseModel):
    apiVersion: Literal["colabbio.io/v1"] = "colabbio.io/v1"
    kind: Literal["ConjectureSpec"] = "ConjectureSpec"
    conjectureId: str = Field(..., min_length=1)
    conjectureHash: str = Field(..., min_length=12, max_length=64)
    studyId: str = "tcga-prad-cribriform-pilot"
    iteration: int = Field(default=1, ge=1, le=10)
    parentRefutedHash: Optional[str] = None
    hypothesis: str = Field(..., min_length=10)
    targetPathway: str = Field(..., min_length=1)
    featurePrototypeTarget: Optional[str] = None
    clinicalEndpoint: Literal[
        "treatment_response",
        "bcr_months",
        "overall_survival",
        "progression_free_survival",
    ] = "treatment_response"
    treatmentFilter: Optional[str] = None
    statisticalTest: Literal[
        "point_biserial_r",
        "welch_ttest",
        "odds_ratio",
        "spearman_rho",
    ] = "point_biserial_r"
    minEffectSize: float = Field(default=0.15, ge=0.0, le=1.0)
    maxPacUncertainty: float = Field(default=0.65, ge=0.0, le=1.0)
    minCohortK: int = Field(default=5, ge=5)
    literaturePmids: list[str] = Field(default_factory=list)


app = FastAPI(
    title="ColabBio Tier-1 Edge Conjecture Agent",
    version="0.2.0",
    description="Stateless, read-only MedVFS two-stage predictive evaluator enforcing k >= 5.",
)


@app.get("/health")
def health() -> dict[str, Any]:
    return {
        "status": "ok",
        "hospitalId": HOSPITAL_ID,
        "medvfsDirExists": MEDVFS_DATA_DIR.exists(),
        "minCohortK": MIN_COHORT_K,
        "runtime": "fastapi",
    }


@app.post("/evaluate")
def evaluate(spec: ConjectureSpecRequest) -> dict[str, Any]:
    try:
        return evaluate_conjecture(spec.model_dump())
    except FileNotFoundError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
