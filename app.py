"""最小可运行后端：供 compose 编排与 Nginx 反向代理演示使用。"""
from flask import Flask, jsonify

app = Flask(__name__)


@app.route("/")
def index():
    return jsonify({"service": "logops-app", "message": "Hello from Flask behind Nginx"})


@app.route("/health")
def health():
    return jsonify({"status": "ok"}), 200


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
