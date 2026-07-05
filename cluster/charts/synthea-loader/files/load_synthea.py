import os
import random
import requests
import psycopg2
import time

OMOP_DSN = os.getenv("OMOP_DSN", "postgresql://omop_user:admin_password@colabbio-db-rw:5432/omop_cdm")
FHIR_ENDPOINT = os.getenv("FHIR_ENDPOINT", "http://colabbio-hapi-fhir:8080/fhir")
PATIENT_COUNT = int(os.getenv("PATIENT_COUNT", "100"))

def generate_patient(i):
    is_male = random.choice([True, False])
    gender_concept_id = 8507 if is_male else 8532
    gender_str = "male" if is_male else "female"
    year = random.randint(1940, 2010)
    month = random.randint(1, 12)
    day = random.randint(1, 28)
    mrn = f"MRN-SYN-{random.randint(100000, 999999)}"
    
    first_names_m = ["James", "John", "Robert", "Michael", "William", "David", "Richard", "Joseph", "Thomas", "Charles"]
    first_names_f = ["Mary", "Patricia", "Jennifer", "Linda", "Elizabeth", "Barbara", "Susan", "Jessica", "Sarah", "Karen"]
    last_names = ["Smith", "Johnson", "Williams", "Brown", "Jones", "Garcia", "Miller", "Davis", "Rodriguez", "Martinez"]
    
    first_name = random.choice(first_names_m if is_male else first_names_f)
    last_name = random.choice(last_names)
    
    return {
        "gender_concept_id": gender_concept_id,
        "year": year, "month": month, "day": day,
        "mrn": mrn,
        "first_name": first_name,
        "last_name": last_name,
        "gender_str": gender_str,
        "birth_date": f"{year}-{month:02d}-{day:02d}"
    }

print(f"Connecting to OMOP database at {OMOP_DSN}...")
# Wait for DB to be ready
for _ in range(5):
    try:
        conn = psycopg2.connect(OMOP_DSN)
        cur = conn.cursor()
        break
    except Exception as e:
        print(f"Waiting for database... {e}")
        time.sleep(3)
else:
    raise Exception("Could not connect to OMOP database.")

print(f"Generating and loading {PATIENT_COUNT} synthetic patients into OMOP and FHIR...")
for i in range(PATIENT_COUNT):
    p = generate_patient(i)
    
    # 1. Insert into OMOP person table
    cur.execute("""
        INSERT INTO person (gender_concept_id, year_of_birth, month_of_birth, day_of_birth, person_source_value, gender_source_value)
        VALUES (%s, %s, %s, %s, %s, %s) RETURNING person_id;
    """, (p["gender_concept_id"], p["year"], p["month"], p["day"], p["mrn"], p["gender_str"].upper()))
    person_id = cur.fetchone()[0]
    
    # 2. Post to FHIR
    fhir_payload = {
        "resourceType": "Patient",
        "identifier": [{"system": "http://colabbio.local/mrn", "value": p["mrn"]}],
        "name": [{"family": p["last_name"], "given": [p["first_name"]]}],
        "gender": p["gender_str"],
        "birthDate": p["birth_date"]
    }
    
    try:
        r = requests.post(f"{FHIR_ENDPOINT}/Patient", json=fhir_payload, timeout=5)
        r.raise_for_status()
    except Exception as e:
        print(f"Failed to post FHIR patient {p['mrn']}: {e}")
    
    if (i + 1) % 10 == 0:
        print(f"Processed {i + 1}/{PATIENT_COUNT} patients...")

conn.commit()
cur.close()
conn.close()
print(f"Successfully finished generating and loading {PATIENT_COUNT} synthetic patients.")
