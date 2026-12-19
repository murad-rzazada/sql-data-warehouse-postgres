FROM python:3.14-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY datasets ./datasets
COPY scripts ./scripts
COPY run_pipeline.py .

RUN useradd --create-home app
USER app

CMD ["python", "run_pipeline.py"]