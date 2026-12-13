import json
import socket
import time
import boto3
from botocore.exceptions import ClientError
from botocore.config import Config


def process(msg, queue, storage, cfg, worker):
    job = json.loads(msg["Body"])
    task = job["task_id"]
    attempt = msg.get("Attributes", {}).get("ApproximateReceiveCount")
    print("START", task, worker, attempt)
    time.sleep(job["delay"])
    result = dict(task_id=task, worker=worker, attempt=attempt, result=job["n"] ** 2)
    try:
        storage.put_object(Bucket=cfg["bucket"], Key=task + ".json", IfNoneMatch="*",
                           Body=json.dumps(result).encode(), ContentType="application/json")
    except ClientError as error:
        if error.response["ResponseMetadata"]["HTTPStatusCode"] != 412:
            raise
        print("ALREADY SAVED", task)
    queue.delete_message(QueueUrl=cfg["queue"], ReceiptHandle=msg["ReceiptHandle"])
    print("ACK", task)


if __name__ == "__main__":
    with open("/etc/ipr.json") as f:
        cfg = json.load(f)
    session = boto3.Session(aws_access_key_id=cfg["key"], aws_secret_access_key=cfg["secret"],
                            region_name="ru-central1")
    sqs = session.client("sqs", endpoint_url="https://message-queue.api.cloud.yandex.net")
    s3 = session.client("s3", endpoint_url="https://storage.yandexcloud.net",
                        config=Config(s3={"addressing_style": "path"}))
    while True:
        response = sqs.receive_message(QueueUrl=cfg["queue"], WaitTimeSeconds=10,
                                       MaxNumberOfMessages=1, AttributeNames=["ApproximateReceiveCount"])
        for message in response.get("Messages", []):
            process(message, sqs, s3, cfg, socket.gethostname())
