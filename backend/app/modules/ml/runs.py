"""Shared by every model: one ml_model_runs row per training attempt, whatever happens."""

import logging
from collections.abc import Callable
from pathlib import Path

import joblib
from sqlalchemy import select, update
from sqlalchemy.orm import Session

from app.core.config import settings
from app.modules.ml.models import DataSource, MLModelRun, RunStatus

log = logging.getLogger(__name__)


def train_run(db: Session, model_type: str, version: str, params: dict, fit: Callable[[MLModelRun], None]) -> MLModelRun:
    """Creates the run row, lets `fit` fill it in (status, metrics, results), and commits. `fit` sets
    status to SUCCESS or INSUFFICIENT_DATA; an exception is recorded as a FAILED run instead of raised.
    A SUCCESS run becomes the active one for its type; any other outcome leaves the previous active run alone."""
    source = DataSource(settings.data_source)
    run = MLModelRun(model_type=model_type, version=version, data_source=source, status=RunStatus.FAILED,
                     params=params, metrics={})
    db.add(run)
    try:
        fit(run)
        if run.status == RunStatus.SUCCESS:
            db.flush()
            db.execute(update(MLModelRun).where(MLModelRun.model_type == model_type, MLModelRun.id != run.id)
                       .values(is_active=False))
            run.is_active = True
    except Exception as e:  # recorded, not hidden: the run row says what happened
        log.exception("%s training failed", model_type)
        db.rollback()
        run = MLModelRun(model_type=model_type, version=version, data_source=source, status=RunStatus.FAILED,
                         params=params, metrics={}, notes=f"{type(e).__name__}: {e}")
        db.add(run)
    db.commit()
    return run


def active_run(db: Session, model_type: str) -> MLModelRun | None:
    return db.scalars(select(MLModelRun).where(MLModelRun.model_type == model_type, MLModelRun.is_active)).first()


def latest_run(db: Session, model_type: str) -> MLModelRun | None:
    """The newest attempt, whatever its outcome."""
    return db.scalars(select(MLModelRun).where(MLModelRun.model_type == model_type)
                      .order_by(MLModelRun.trained_at.desc(), MLModelRun.id.desc())).first()


def save_artifact(run: MLModelRun, obj) -> None:
    """Saves a fitted model with joblib under settings.ml_dir; the run row remembers where."""
    folder = Path(settings.ml_dir)
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{run.model_type}-{run.id}.joblib"
    joblib.dump(obj, path)
    run.artifact_path = path.as_posix()
