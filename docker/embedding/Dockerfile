FROM public.ecr.aws/lambda/python:3.12

WORKDIR /var/task

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Pre-download model at build time so cold starts have zero download latency
ENV MODEL_CACHE_DIR=/opt/model
RUN python3 -c "from sentence_transformers import SentenceTransformer; SentenceTransformer('BAAI/bge-small-en-v1.5', cache_folder='/opt/model')"

COPY embedding_handler.py .

CMD ["embedding_handler.handler"]
