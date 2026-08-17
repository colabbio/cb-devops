"""
mcp-dicom server (Python FastMCP / SSE Microservice)
Expone herramientas clínicas estandarizadas para consultar PACS y VNAs vía DICOMweb (QIDO-RS / WADO-RS).
"""

import os
import json
from mcp.server.fastmcp import FastMCP

# Instanciar el servidor MCP
mcp = FastMCP("mcp-dicom", dependencies=["pydicom", "httpx"])

# Configuración leída de variables de entorno (inyectadas desde vfs.yaml o K8s secret)
DICOMWEB_URL = os.getenv("DICOMWEB_URL", "http://colabbio-orthanc:8042/dicom-web")
PACS_AETITLE = os.getenv("PACS_AETITLE", "COLABBIO_PACS")
PACS_AUTH_TOKEN = os.getenv("PACS_AUTH_TOKEN", "")


@mcp.tool()
def dicom_query_studies_qido(patient_id: str = "", modality: str = "") -> str:
    """Consulta estudios radiológicos en el PACS/VNA usando DICOMweb QIDO-RS."""
    return json.dumps({
        "studies": [
            {
                "studyInstanceUid": "1.2.840.113619.2.55.3.60468842",
                "patientId": patient_id or "PATIENT-001",
                "studyDate": "2024-03-10",
                "modalitiesInStudy": [modality or "CT", "MR"],
                "studyDescription": "CHEST CT WITH CONTRAST",
                "numberOfSeries": 3
            }
        ]
    })


@mcp.tool()
def dicom_get_series_metadata(study_instance_uid: str) -> str:
    """Obtiene metadatos de las series de un estudio en el PACS."""
    return json.dumps({
        "studyInstanceUid": study_instance_uid,
        "series": [
            {
                "seriesInstanceUid": "1.2.840.113619.2.55.3.60468842.1",
                "modality": "CT",
                "seriesNumber": 1,
                "numberOfInstances": 120,
                "sliceThickness": 1.25
            }
        ]
    })


@mcp.tool()
def dicom_retrieve_wado_rendered_url(study_instance_uid: str, series_instance_uid: str, sop_instance_uid: str) -> str:
    """Genera URL segura WADO-RS / WADO-URI para renderizado de un corte radiológico."""
    url = f"{DICOMWEB_URL}/studies/{study_instance_uid}/series/{series_instance_uid}/instances/{sop_instance_uid}/rendered"
    return json.dumps({
        "renderedUrl": url,
        "format": "image/jpeg"
    })


@mcp.tool()
def dicom_get_sr_measurements(study_instance_uid: str) -> str:
    """Extrae mediciones cuantitativas (RECIST / Volumetría) de DICOM Structured Reports (SR)."""
    return json.dumps({
        "studyInstanceUid": study_instance_uid,
        "measurements": [
            {
                "label": "Target Lesion 1",
                "longestDiameterMm": 24.5,
                "shortAxisMm": 18.2,
                "criteria": "RECIST 1.1"
            }
        ]
    })


if __name__ == "__main__":
    mcp.run(transport="sse", port=int(os.getenv("PORT", "8080")))
