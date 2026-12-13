import base64
import json
import os
import uuid
import boto3


def handler(event, context):
    body = event["body"]
    if event.get("isBase64Encoded"):
        body = base64.b64decode(body)
    data = json.loads(body)
    job = {"task_id": str(uuid.uuid4()), "n": int(data["n"]),
           "delay": 90 if data.get("slow") else 20}
    client = boto3.client("sqs", endpoint_url="https://message-queue.api.cloud.yandex.net",
                          region_name="ru-central1", aws_access_key_id=os.environ["KEY_ID"],
                          aws_secret_access_key=os.environ["SECRET"])
    client.send_message(QueueUrl=os.environ["QUEUE"], MessageBody=json.dumps(job))
    return {"statusCode": 202, "body": json.dumps(job) + "\n"}
