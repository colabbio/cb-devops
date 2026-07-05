-- ColabBio OMOP CDM v5.4 — Minimal schema for development
-- Loaded automatically by postgres docker-entrypoint-initdb.d

SET client_min_messages TO WARNING;

-- ─── Core OMOP tables (minimal subset for MedVFS dev/testing) ───────────────

CREATE TABLE IF NOT EXISTS concept (
    concept_id          INTEGER     NOT NULL PRIMARY KEY,
    concept_name        VARCHAR(255) NOT NULL,
    domain_id           VARCHAR(20),
    vocabulary_id       VARCHAR(20),
    concept_class_id    VARCHAR(20),
    standard_concept    CHAR(1),
    concept_code        VARCHAR(50),
    valid_start_date    DATE,
    valid_end_date      DATE,
    invalid_reason      CHAR(1)
);

CREATE TABLE IF NOT EXISTS person (
    person_id                   BIGSERIAL   PRIMARY KEY,
    gender_concept_id           INTEGER     NOT NULL DEFAULT 0,
    year_of_birth               INTEGER     NOT NULL,
    month_of_birth              INTEGER,
    day_of_birth                INTEGER,
    race_concept_id             INTEGER     DEFAULT 0,
    ethnicity_concept_id        INTEGER     DEFAULT 0,
    person_source_value         VARCHAR(50),
    gender_source_value         VARCHAR(50)
);

CREATE TABLE IF NOT EXISTS condition_occurrence (
    condition_occurrence_id     BIGSERIAL   PRIMARY KEY,
    person_id                   BIGINT      NOT NULL REFERENCES person(person_id),
    condition_concept_id        INTEGER     NOT NULL DEFAULT 0,
    condition_start_date        DATE        NOT NULL,
    condition_end_date          DATE,
    condition_source_value      VARCHAR(50)
);

CREATE TABLE IF NOT EXISTS measurement (
    measurement_id              BIGSERIAL   PRIMARY KEY,
    person_id                   BIGINT      NOT NULL REFERENCES person(person_id),
    measurement_concept_id      INTEGER     NOT NULL DEFAULT 0,
    measurement_date            DATE        NOT NULL,
    value_as_number             NUMERIC,
    unit_concept_id             INTEGER     DEFAULT 0,
    unit_source_value           VARCHAR(50),
    measurement_source_value    VARCHAR(50)
);

CREATE TABLE IF NOT EXISTS drug_exposure (
    drug_exposure_id            BIGSERIAL   PRIMARY KEY,
    person_id                   BIGINT      NOT NULL REFERENCES person(person_id),
    drug_concept_id             INTEGER     NOT NULL DEFAULT 0,
    drug_exposure_start_date    DATE        NOT NULL,
    drug_exposure_end_date      DATE,
    drug_source_value           VARCHAR(50)
);

-- ─── Seed concepts ───────────────────────────────────────────────────────────
INSERT INTO concept (concept_id, concept_name, domain_id) VALUES
  (8507,    'Male',             'Gender'),
  (8532,    'Female',           'Gender'),
  (3004249, 'Hemoglobin A1c',   'Measurement'),
  (3034703, 'Fasting glucose',  'Measurement'),
  (3038553, 'BMI',              'Measurement'),
  (201826,  'Type 2 diabetes',  'Condition'),
  (44054006,'Pre-diabetes',     'Condition')
ON CONFLICT DO NOTHING;

-- ─── Synthetic patients (10 dev records) ────────────────────────────────────
INSERT INTO person (gender_concept_id, year_of_birth, month_of_birth, gender_source_value, person_source_value) VALUES
  (8532, 1965, 3,  'F', 'SYNTH-001'),
  (8507, 1972, 7,  'M', 'SYNTH-002'),
  (8532, 1958, 11, 'F', 'SYNTH-003'),
  (8507, 1980, 1,  'M', 'SYNTH-004'),
  (8532, 1990, 6,  'F', 'SYNTH-005'),
  (8507, 1955, 9,  'M', 'SYNTH-006'),
  (8532, 1968, 4,  'F', 'SYNTH-007'),
  (8507, 1975, 12, 'M', 'SYNTH-008'),
  (8532, 1983, 8,  'F', 'SYNTH-009'),
  (8507, 1960, 2,  'M', 'SYNTH-010');

-- ─── Synthetic measurements (HbA1c + BMI) ───────────────────────────────────
INSERT INTO measurement (person_id, measurement_concept_id, measurement_date, value_as_number, unit_source_value)
SELECT
  p.person_id,
  m.concept_id,
  CURRENT_DATE - (random() * 365)::int,
  CASE m.concept_id
    WHEN 3004249 THEN round((5.5 + random() * 4)::numeric, 1)  -- HbA1c 5.5-9.5
    WHEN 3038553 THEN round((20 + random() * 20)::numeric, 1)  -- BMI 20-40
  END,
  CASE m.concept_id WHEN 3004249 THEN '%' ELSE 'kg/m2' END
FROM person p
CROSS JOIN (VALUES (3004249), (3038553)) AS m(concept_id);

-- ─── Synthetic conditions ────────────────────────────────────────────────────
INSERT INTO condition_occurrence (person_id, condition_concept_id, condition_start_date)
SELECT person_id, 201826, CURRENT_DATE - (random() * 1000)::int
FROM person
WHERE person_id IN (1, 3, 5, 7, 9);
