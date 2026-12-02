#!/usr/bin/env python3
"""Command line client for the VoxAI public API (https://www.voxelai.ai/docs/public-api).

Set the API token (account menu → API, starts with vtx_) in the environment, or save it in
~/.config/voxelai/token (one line, chmod 600):

    export VOXELAI_TOKEN=vtx_...

Examples:

    Tools/voxelai.py credits
    Tools/voxelai.py image --prompt "voxel andean condor, wings spread" --name condor --style "Minecraft style"
    Tools/voxelai.py model --image Assets/Concepts/condor.png --name condor --wait --convert usdz -o condor.usdz
    Tools/voxelai.py model --asset-id ASSET --name condor --wait --download vox -o condor.vox
    Tools/voxelai.py rig ASSET --model-format vox --cube-size 0.032 --wait --convert glb -o condor_rig.glb
    Tools/voxelai.py status ASSET
    Tools/voxelai.py download ASSET --format glb -o condor.glb
    Tools/voxelai.py convert ASSET --to usdz -o condor.usdz

Commands that spend credits print the price and ask before sending; pass --yes to skip the question.
Only the Python standard library is used.
"""
import argparse
import json
import mimetypes
import os
import sys
import time
import urllib.error
import urllib.request
import uuid

DEFAULT_BASE_URL = "https://api.voxelai.ai/api/v1"
IMAGE_MODELS = ["voxaiImage", "nanobanana", "nanobanana2", "nanobananaPro"]
MODEL_FORMATS = ["voxai_v3", "voxai_v1", "voxai_v2", "hunyuan_3d"]
NATIVE_FORMATS = ["vox", "glb", "png", "zip"]
CONVERT_FORMATS = {"vox": ["glb", "fbx", "obj", "usdz", "usd", "stl"], "glb": ["fbx", "obj"]}


class APIError(Exception):
    pass


class Client:
    def __init__(self, token, base_url=DEFAULT_BASE_URL, verbose=False):
        self.token = token
        self.base_url = base_url.rstrip("/")
        self.verbose = verbose

    def request(self, method, path, json_body=None, fields=None, files=None, raw=False):
        """Send a request. JSON body, or multipart form when fields/files are given."""
        headers = {"Authorization": f"Bearer {self.token}", "Accept": "application/json"}
        data = None
        if files or fields is not None:
            data, content_type = encode_multipart(fields or {}, files or {})
            headers["Content-Type"] = content_type
        elif json_body is not None:
            data = json.dumps(json_body).encode()
            headers["Content-Type"] = "application/json"
        url = self.base_url + path
        if self.verbose:
            print(f"> {method} {url}", file=sys.stderr)
        req = urllib.request.Request(url, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=600) as resp:
                body = resp.read()
        except urllib.error.HTTPError as e:
            detail = e.read().decode(errors="replace")
            raise APIError(f"{method} {path} failed with HTTP {e.code}: {explain(e.code)}\n{detail}") from None
        except urllib.error.URLError as e:
            raise APIError(f"could not reach {url}: {e.reason}") from None
        if raw:
            return body
        payload = json.loads(body or b"{}")
        if self.verbose:
            print(json.dumps(payload, indent=2), file=sys.stderr)
        if isinstance(payload, dict) and payload.get("success") is False:
            raise APIError(f"{method} {path} failed: {json.dumps(payload)}")
        return payload.get("data", payload) if isinstance(payload, dict) else payload

    # Endpoints

    def credits(self):
        return self.request("GET", "/credits")

    def generate_image(self, prompt=None, name=None, image=None, image_model=None, number=None,
                       style=None, image_style=None, enhance=False, auto_prompt=False):
        if image:
            fields = {"name": name, "imageModel": image_model, "imageNumber": number,
                      "imageStyle": image_style, "prompt": prompt}
            if auto_prompt:
                fields["autoPrompt"] = "true"
            return self.request("POST", "/generate/image", fields=fields, files={"image": image})
        body = {"prompt": prompt, "name": name, "imageModel": image_model, "imageNumber": number,
                "style": style, "promptEnhancement": enhance or None}
        return self.request("POST", "/generate/image", json_body=drop_none(body))

    def generate_3d(self, name, model_format, image=None, asset_id=None, cube_size=None):
        if image:
            fields = {"name": name, "format": model_format, "cubeSize": cube_size}
            return self.request("POST", "/generate/3d", fields=fields, files={"image": image})
        body = {"assetId": asset_id, "name": name, "format": model_format, "cubeSize": cube_size}
        return self.request("POST", "/generate/3d", json_body=drop_none(body))

    def revoxelize(self, asset_id, model_format, x, y, z, extra):
        body = {"assetId": asset_id, "model_format": model_format, "x": x, "y": y, "z": z, **extra}
        return self.request("POST", "/tools/revoxelize", json_body=body)

    def rig(self, asset_id, model_format, cube_size, better=False, extra=None):
        body = {"assetId": asset_id, "model_format": model_format, "cube_size": cube_size, **(extra or {})}
        if better:
            body["better_rigging"] = True
        return self.request("POST", "/tools/rigging", json_body=body)

    def asset(self, asset_id):
        return self.request("GET", f"/assets/{asset_id}")

    def asset_group(self, group_id):
        return self.request("GET", f"/asset-groups/{group_id}")

    def download_url(self, asset_id, fmt):
        return self.request("POST", f"/assets/{asset_id}/download-url", json_body={"format": fmt})

    def download_convert(self, asset_id, input_format, output_format):
        body = {"inputFormat": input_format, "outputFormat": output_format}
        return self.request("POST", f"/assets/{asset_id}/download-convert", json_body=body, raw=True)

    # Helpers

    def wait(self, asset_id=None, group_id=None, interval=5.0, timeout=1800.0):
        """Poll an asset or asset group until it is completed or failed."""
        deadline = time.monotonic() + timeout
        last = None
        while True:
            info = self.asset_group(group_id) if group_id else self.asset(asset_id)
            status = find_status(info)
            if status != last:
                print(f"{group_id or asset_id}: {status}", file=sys.stderr)
                last = status
            if status == "completed":
                return info
            if status == "failed":
                raise APIError(f"{group_id or asset_id} failed: {json.dumps(info)}")
            if time.monotonic() > deadline:
                raise APIError(f"gave up waiting for {group_id or asset_id} after {timeout:.0f}s")
            time.sleep(interval)

    def save_native(self, asset_id, fmt, out):
        info = self.download_url(asset_id, fmt)
        out = out or info.get("filename") or f"{asset_id}.{fmt}"
        try:
            with urllib.request.urlopen(info["url"], timeout=600) as resp:  # signed URL, no token
                data = resp.read()
        except (urllib.error.URLError, OSError) as e:
            raise APIError(f"download of {asset_id} failed: {e}") from None
        with open(out, "wb") as f:
            f.write(data)
        return out

    def save_converted(self, asset_id, input_format, output_format, out):
        data = self.download_convert(asset_id, input_format, output_format)
        out = out or f"{asset_id}.{output_format}"
        with open(out, "wb") as f:
            f.write(data)
        return out


def encode_multipart(fields, files):
    boundary = "----voxelai" + uuid.uuid4().hex
    parts = []
    for key, value in fields.items():
        if value is None:
            continue
        parts.append(f'--{boundary}\r\nContent-Disposition: form-data; name="{key}"\r\n\r\n{value}\r\n'.encode())
    for key, path in files.items():
        filename = os.path.basename(path)
        mime = mimetypes.guess_type(filename)[0] or "application/octet-stream"
        with open(path, "rb") as f:
            content = f.read()
        parts.append(f'--{boundary}\r\nContent-Disposition: form-data; name="{key}"; filename="{filename}"\r\n'
                     f'Content-Type: {mime}\r\n\r\n'.encode() + content + b"\r\n")
    parts.append(f"--{boundary}--\r\n".encode())
    return b"".join(parts), f"multipart/form-data; boundary={boundary}"


def read_token_file(path=os.path.expanduser("~/.config/voxelai/token")):
    try:
        with open(path) as f:
            return f.read().strip() or None
    except OSError:
        return None


def drop_none(d):
    return {k: v for k, v in d.items() if v is not None}


def find_status(info):
    if isinstance(info, dict):
        for key in ("status", "state"):
            if isinstance(info.get(key), str):
                return info[key]
        for value in info.values():
            if isinstance(value, dict):
                status = find_status(value)
                if status:
                    return status
    return None


def explain(code):
    return {400: "invalid input, not enough credits, or asset not ready",
            401: "missing, invalid or revoked token",
            403: "token lacks the scope, or the asset belongs to someone else",
            404: "asset or asset group not found",
            429: "too many tasks running (at most 5)",
            502: "upstream prompt service failed"}.get(code, "server error")


def parse_params(pairs):
    """--param key=value pairs; values are read as JSON when they parse (numbers, true, false)."""
    extra = {}
    for pair in pairs or []:
        key, _, value = pair.partition("=")
        try:
            extra[key] = json.loads(value)
        except json.JSONDecodeError:
            extra[key] = value
    return extra


def image_cost(model, number):
    return 15 if model in (None, "voxaiImage") else {"nanobanana": 6, "nanobanana2": 10, "nanobananaPro": 16}[model] * (number or 1)


def confirm(args, what, credits):
    print(f"{what} costs {credits} credits.", file=sys.stderr)
    if args.yes:
        return
    if not sys.stdin.isatty():
        sys.exit("refusing to spend credits without a terminal; pass --yes")
    if input("Continue? [y/N] ").strip().lower() not in ("y", "yes"):
        sys.exit("cancelled")


def finish(client, args, asset_id, native_format="vox"):
    """Shared --wait / --download / --convert handling for commands that make one asset."""
    if not (args.wait or args.download or args.convert):
        return
    client.wait(asset_id=asset_id, interval=args.interval, timeout=args.timeout)
    if args.download:
        print(client.save_native(asset_id, args.download, args.output))
    if args.convert:
        print(client.save_converted(asset_id, native_format, args.convert, args.output))


def add_finish_args(p):
    p.add_argument("--wait", action="store_true", help="poll until the asset is completed")
    p.add_argument("--download", choices=NATIVE_FORMATS, help="after waiting, save the native file in this format")
    p.add_argument("--convert", choices=CONVERT_FORMATS["vox"], help="after waiting, convert the voxel model and save it")
    p.add_argument("-o", "--output", help="output path for --download or --convert")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base-url", default=os.environ.get("VOXELAI_BASE_URL", DEFAULT_BASE_URL))
    parser.add_argument("--yes", action="store_true", help="spend credits without asking")
    parser.add_argument("--interval", type=float, default=5.0, help="seconds between status polls")
    parser.add_argument("--timeout", type=float, default=1800.0, help="seconds to wait before giving up")
    parser.add_argument("-v", "--verbose", action="store_true", help="print requests and responses")
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("credits", help="show the credit balance")

    p = sub.add_parser("image", help="text-to-image, or image-to-image with --image")
    p.add_argument("--prompt")
    p.add_argument("--name", required=True)
    p.add_argument("--image", help="reference image for image-to-image")
    p.add_argument("--model", choices=IMAGE_MODELS, default="voxaiImage")
    p.add_argument("--number", type=int, choices=range(1, 6), help="images to make, 1-5 (voxaiImage always makes 4)")
    p.add_argument("--style", help='text-to-image style, e.g. "Minecraft style"')
    p.add_argument("--image-style", help="image-to-image style (required for nanobanana models)")
    p.add_argument("--enhance", action="store_true", help="prompt enhancement (text-to-image only)")
    p.add_argument("--auto-prompt", action="store_true", help="derive the prompt from the image")
    p.add_argument("--wait", action="store_true", help="poll until every image is done")
    p.add_argument("--save-dir", help="after waiting, save every image as PNG here")

    p = sub.add_parser("model", help="generate a 3D voxel model from an image file or an image asset")
    src = p.add_mutually_exclusive_group(required=True)
    src.add_argument("--image", help="image file to upload")
    src.add_argument("--asset-id", help="image asset from the library")
    p.add_argument("--name", required=True)
    p.add_argument("--format", choices=MODEL_FORMATS, default="voxai_v3")
    p.add_argument("--cube-size", type=float, help="voxel cube size, e.g. 0.032")
    add_finish_args(p)

    p = sub.add_parser("revoxelize", help="re-voxelize a 3D asset at a new size")
    p.add_argument("asset_id")
    p.add_argument("--model-format", required=True)
    p.add_argument("-x", type=int, required=True, help="voxel grid size")
    p.add_argument("-y", type=int, required=True, help="voxel grid size")
    p.add_argument("-z", type=int, required=True, help="voxel grid size")
    p.add_argument("--filling", action="store_true", help="+2 credits")
    p.add_argument("--merge-cube", action="store_true", help="+2 credits")
    p.add_argument("--param", action="append", metavar="KEY=VALUE", help="other API parameters")
    add_finish_args(p)

    p = sub.add_parser("rig", help="split a 3D asset into parts and rig it")
    p.add_argument("asset_id")
    p.add_argument("--model-format", required=True)
    p.add_argument("--cube-size", type=float, required=True)
    p.add_argument("--better", action="store_true", help="better_rigging (100 credits instead of 30)")
    p.add_argument("--param", action="append", metavar="KEY=VALUE", help="other API parameters, e.g. partsam_preset=...")
    add_finish_args(p)

    p = sub.add_parser("status", help="show an asset's status")
    p.add_argument("asset_id")
    p.add_argument("--group", action="store_true", help="the id is an asset group")
    p.add_argument("--wait", action="store_true")

    p = sub.add_parser("download", help="save a native file (vox, glb, png, zip)")
    p.add_argument("asset_id")
    p.add_argument("--format", choices=NATIVE_FORMATS, default="vox")
    p.add_argument("-o", "--output")

    p = sub.add_parser("convert", help="convert and save a 3D file")
    p.add_argument("asset_id")
    p.add_argument("--from", dest="input_format", choices=sorted(CONVERT_FORMATS), default="vox")
    p.add_argument("--to", dest="output_format", required=True, choices=sorted({f for v in CONVERT_FORMATS.values() for f in v}))
    p.add_argument("-o", "--output")

    args = parser.parse_args(argv)
    token = os.environ.get("VOXELAI_TOKEN") or read_token_file()
    if not token:
        sys.exit("set VOXELAI_TOKEN, or save the token in ~/.config/voxelai/token (account menu → API)")
    client = Client(token, args.base_url, args.verbose)

    try:
        if args.command == "credits":
            print(json.dumps(client.credits(), indent=2))

        elif args.command == "image":
            if not args.image and not args.prompt:
                sys.exit("text-to-image needs --prompt")
            if args.image and args.enhance:
                sys.exit("--enhance is text-to-image only")
            if args.image and args.model != "voxaiImage" and not (args.image_style or args.auto_prompt):
                sys.exit("nanobanana image-to-image needs --image-style or --auto-prompt")
            confirm(args, f"{args.model} image", image_cost(args.model, args.number))
            result = client.generate_image(args.prompt, args.name, args.image, args.model, args.number,
                                           args.style, args.image_style, args.enhance, args.auto_prompt)
            print(json.dumps(result, indent=2))
            if args.wait or args.save_dir:
                client.wait(group_id=result["assetGroupId"], interval=args.interval, timeout=args.timeout)
                if args.save_dir:
                    os.makedirs(args.save_dir, exist_ok=True)
                    for i, a in enumerate(result.get("assets", []), 1):
                        out = os.path.join(args.save_dir, f"{args.name}_{i}.png")
                        print(client.save_native(a["assetId"], "png", out))

        elif args.command == "model":
            confirm(args, "3D generation", 30)
            result = client.generate_3d(args.name, args.format, args.image, args.asset_id, args.cube_size)
            print(json.dumps(result, indent=2))
            finish(client, args, result["assetId"])

        elif args.command == "revoxelize":
            extra = parse_params(args.param)
            if args.filling:
                extra["filling"] = True
            if args.merge_cube:
                extra["merge_cube"] = True
            confirm(args, "Re-voxelize", 2 + 2 * args.filling + 2 * args.merge_cube)
            result = client.revoxelize(args.asset_id, args.model_format, args.x, args.y, args.z, extra)
            print(json.dumps(result, indent=2))
            finish(client, args, result.get("assetId", args.asset_id))

        elif args.command == "rig":
            confirm(args, "Better rigging" if args.better else "Rigging", 100 if args.better else 30)
            result = client.rig(args.asset_id, args.model_format, args.cube_size, args.better, parse_params(args.param))
            print(json.dumps(result, indent=2))
            finish(client, args, result.get("assetId", args.asset_id))

        elif args.command == "status":
            if args.wait:
                info = client.wait(asset_id=None if args.group else args.asset_id,
                                   group_id=args.asset_id if args.group else None,
                                   interval=args.interval, timeout=args.timeout)
            else:
                info = client.asset_group(args.asset_id) if args.group else client.asset(args.asset_id)
            print(json.dumps(info, indent=2))

        elif args.command == "download":
            print(client.save_native(args.asset_id, args.format, args.output))

        elif args.command == "convert":
            if args.output_format not in CONVERT_FORMATS[args.input_format]:
                sys.exit(f"{args.input_format} converts to {', '.join(CONVERT_FORMATS[args.input_format])}")
            print(client.save_converted(args.asset_id, args.input_format, args.output_format, args.output))
    except APIError as e:
        sys.exit(str(e))


if __name__ == "__main__":
    main()
