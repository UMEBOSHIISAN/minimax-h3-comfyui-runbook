# MiniMax H3 on ComfyUI — 8GB VRAM runbook

MiniMax H3（動画＋音声を同時生成するモデル）を、**VRAM 8GB 級の GPU** で
ComfyUI ネイティブ構成のまま動かすための実測ベースの手順書と設定一式。

「公式テンプレートは 24GB 級が前提に見えるが、8GB でも本当に回るのか」を
実機で検証し、2026-11-19 に 5 秒動画×2本・15 秒動画×1本の生成成功と
所要時間・VRAM の実測まで取った構成をそのまま公開用に整理したもの。

## 実測サマリー（RTX 3060 Ti 8GB / Ryzen 7 5700X / RAM 48GB）

| length | 生成秒数 | 解像度 | steps | 所要時間 | ピーク VRAM |
|---|---|---|---|---|---|
| 124 | 5.17 秒 | 768×512 | 20 | 約 285〜298 秒 | 7,538〜7,571 MiB |
| 361 | 15.08 秒 | 768×512 | 20 | 約 1,330 秒（約22分） | 7,579 MiB |

要点：**長さは VRAM ではなく時間に効く**（ピーク VRAM は長さによらず約 7.5GB）。
出力は H.264 / 24fps ＋ AAC 音声（H3 が音声も同時生成する）。

## 必要環境

- ComfyUI **0.30.0 以降**（H3 ネイティブ対応が入った版）。検証は **0.37.0**
- PyTorch の **CUDA 13 ビルド**（`int8_convrot` ファイルを使うため。使えない環境では fp8_scaled 系を選ぶ）
- GPU：VRAM 8GB 級で動作確認済み（`--lowvram` 前提）。システム RAM はオフロード先になるので潤沢なほどよい（検証機 48GB）
- ディスク：モデル約 40GB ＋ 生成物の空き

## モデル（4ファイル、合計 約40GB）

入手先は Hugging Face の **Comfy-Org/MiniMax-H3**（ComfyUI 向け変換済みファイル）。
原典は MiniMaxAI/MiniMax-H3。ファイル名で検索すれば該当ファイルに辿り着ける。

| 役割 | ファイル | 配置先 | サイズ目安 |
|---|---|---|---|
| Diffusion (UNET) | `minimax_h3_fl2va_pruned_int8_convrot.safetensors` | `diffusion_models/` | 約 21 GB |
| Text encoder (CLIP) | `qwen3vl_32b_minimax_h3_nvfp4_awq.safetensors` | `text_encoders/` | 約 15.7 GB |
| 映像 VAE | `minimax_h3_video_vae_int8_convrot.safetensors` | `vae/` | 約 2.8 GB |
| 音声 VAE | `minimax_h3_audio_vae_fp32.safetensors` | `vae/` | 約 0.6 GB |

※ 公式テンプレートは Turbo LoRA（約 2GB）も要求リストに含むが、本構成では使わない。

> **ライセンス注意**：H3 の重みは MiniMax H3 Community License で、
> 米国・EU・英国・韓国は適用地域から除外されている。利用前に必ず
> モデルカードのライセンスを確認すること。

## クイックスタート

```bash
# 1. モデルを配置（ComfyUI の models/ 配下、または extra_model_paths.yaml で外部フォルダ参照）

# 2. サーバ起動（GPU ホスト上）
python main.py --listen 0.0.0.0 --port 8188 \
  --lowvram --disable-pinned-memory --use-sage-attention --fast fp16_accumulation

# 3. 生成を投入して完了まで待つ（このリポジトリの scripts を使用）
scripts/vram_monitor.sh ./run-output 2 &   # 任意：VRAM 計測
python3 scripts/run_workflow.py --workflow workflows/t2v_scooter_sunset.json

# 4. 後片付け：モデルをアンロードして VRAM を返す
scripts/free_cache.sh
```

手順の詳細・計測方法・トラブルシューティングは **[docs/RUNBOOK.md](docs/RUNBOOK.md)** が正本。

## リポジトリ構成

```
README.md            このファイル
docs/RUNBOOK.md      手順の正本（日本語）
workflows/           実測で成功した API 形式ワークフロー JSON ×3
scripts/             投入ランナー / VRAM モニター / /free / 設定サンプル
examples/            使用したプロンプト ×3（日本語台詞の例つき）
```

ワークフロー3本の差分はプロンプト・length・seed・出力名だけで、ノード構成は同一。
環境固有の値（ホスト名・アドレス・アカウント）はリポジトリに含めず、
`scripts/config.example.sh` を `scripts/config.sh` にコピーしてローカル設定する形式にしてある。
スクリプトは `config.sh` を自動で読まないので、実行するシェルで `source scripts/config.sh` を先に実行すること
（`COMFY_API_BASE` などの環境変数が設定される）。
