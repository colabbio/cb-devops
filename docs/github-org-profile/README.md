# ColabBio — Sovereign Clinical & Open-Science BioAI Infrastructure

> **"The data doesn't move; the model goes to the data."**

**ColabBio** (`https://colabbio.org`) bridges open-source computational biology (`Nextflow`/`nf-core`, `PyTorch`, `OpenSlide`) and regulated hospital perimeters (`HL7 FHIR R4`, `OMOP CDM`, `DICOMweb`, `OMERO`) through declarative YAML contracts and zero-copy POSIX virtualization.

---

## Open-Source Core Repositories (Apache License 2.0)

| Repository | Role | Highlights |
| :--- | :--- | :--- |
| **[`cb-vfs`](https://github.com/colabbio/cb-vfs)** | **MedVFS Data-Plane Engine** (Go) | Read-only FUSE POSIX streaming, 4 MB LRU block cache, 3-level format-aware prefetch (`.svs`, `.dcm`, `.bam`), >80% bandwidth savings, SHA-256 `manifest.json` lineage. |
| **[`SlideLab`](https://github.com/colabbio/SlideLab)** | **Zero-Disk WSI Streaming & QC** (Python) | On-the-fly gigapixel pathology tile extraction, tissue/blur/pen QC, Macenko normalization, and Polarized Attentional Certainty (PAC). |
| **[`WSI_MIL`](https://github.com/colabbio/WSI_MIL)** | **Interpretable Multiple Instance Learning** | PyTorch implementations of ABMIL, TransMIL, ProtoMIL, CoxMIL, and PAC uncertainty scoring. |
| **[`cb-slidelab-abmil`](https://github.com/colabbio/cb-slidelab-abmil)** | **Reference Nextflow DSL2 Pipeline** | Standalone 5-minute TCGA quickstart (`-profile standalone`), SLURM/Singularity HPC profiles, and optional MLOps deployment. |

---

## Open-Core Architecture

- **Open Science & Academic Core (Apache 2.0):** `MedVFS`, `SlideLab`, `WSI_MIL`, reference Nextflow pipelines, and declarative JSON Schemas (`vfs.yaml`, `study.yaml`, `model.yaml`, `app.yaml`).
- **ColabBio Institutional & Hospital Edge Platform:** Sovereign `cb-node` appliance, Dual-Hop clinical credential proxies, DPO `CohortSecurityBoundary` with real-time *Kill-Switch*, signed `.cbundle` air-gapped OCI distribution, and `cb-workstation` multimodal clinical shell.
