# RUNBOOK — MiniMax H3 を ComfyUI で回す（VRAM 8GB 級）

2026-11-19 の実測に基づく手順の正本。検証機の構成：

- GPU：RTX 3060 Ti（VRAM 8GB）
- CPU / RAM：Ryzen 7 5700X / 48GB
- ComfyUI 0.37.0（H3 ネイティブノード）
- 到達経路：運用ホスト →踏み台→ GPU ホストの入れ子 SSH（本書では `<JUMP_HOST>` `<USER>@<GPU_HOST>` と表記）

---

## 1. 全体像

```
[運用ホスト] --SSH(入れ子)--> [GPUホスト]
                                  ComfyUI (port 8188, --lowvram)
                                  ├─ POST /prompt        生成投入
                                  ├─ GET  /history/<id>  完了確認
                                  └─ POST /free          モデル解放
                                  モデル置き場（extra_model_paths で参照）
```

生成は ComfyUI の HTTP API だけで完結する。GUI は不要。
投入・待機・結果記録は `scripts/run_workflow.py` が担う。

## 2. モデル配置

必要ファイルは README の表の4つ（Hugging Face `Comfy-Org/MiniMax-H3` から取得）。
配置は ComfyUI の `models/` 直下でもよいが、検証機ではモデル共用フォルダを
`extra_model_paths.yaml` で参照している：

```yaml
# <COMFYUI_DIR>/extra_model_paths.yaml
comfyui:
    base_path: <MODEL_LIBRARY_DIR>
    checkpoints: checkpoints
    diffusion_models: diffusion_models
    loras: loras
    vae: vae
    text_encoders: text_encoders
```

この場合、実ファイルは `<MODEL_LIBRARY_DIR>/diffusion_models/...` 等に置く。
ワークフロー側はファイル名だけで参照するので、どちらの配置でも JSON は無変更でよい。

## 3. サーバ起動

検証機の起動コマンド（作業ディレクトリは ComfyUI 本体）：

```bash
cd <COMFYUI_DIR>
python main.py --listen 0.0.0.0 --port 8188 \
  --lowvram --disable-pinned-memory --use-sage-attention --fast fp16_accumulation
```

- `--lowvram` が 8GB 動作の要。モデルは動的にステージングされ、律速はメモリ転送側になる
- `--fast fp16_accumulation` は検証機の既存設定に含まれていたためそのまま使った。
  なお同機での過去の A/B 実測では、このフラグ単体の効果は誤差範囲だった（外してもよい）
- 起動確認：`curl http://127.0.0.1:8188/system_stats` が JSON を返せばよい

常駐させる場合は nohup / systemd --user 等でデタッチし、ログをファイルに残す。
SSH セッションに紐づけると回線断で一緒に死ぬので、長時間生成の前に必ずデタッチしておく。

## 4. 生成の投入

ワークフローは API 形式 JSON（`workflows/` の3本が実測成功品）。
差分はノード「7」(MiniMaxH3ImageToVideo) の `prompt` / `length` と、
ノード「11」の `noise_seed`、ノード「25」の `filename_prefix` だけ。

```bash
# GPU ホスト上で（または API に届く場所から）
python3 scripts/run_workflow.py \
  --workflow workflows/t2v_pudding_comedy_15s.json \
  --out-dir ./run-output --timeout 3600
```

ランナーは `POST /prompt` で投入し、`GET /history/<prompt_id>` を5秒間隔で
ポーリングして、完了時に `result.json`（prompt_id / status / wall_sec / outputs /
失敗時は errors）へ記録する。

15 秒版は約22分かかる。SSH 越しに前台で待たず、GPU ホスト側で
`nohup python3 run_workflow.py ... > runner.log 2>&1 &` とデタッチし、
`result.json` の出現をポーリングする運用が安定する。

### ワークフローの要点

| ノード | 値 | 備考 |
|---|---|---|
| UNETLoader | `minimax_h3_fl2va_pruned_int8_convrot.safetensors` | FL2VA 版 int8 |
| CLIPLoader | `qwen3vl_32b_minimax_h3_nvfp4_awq.safetensors`, type `minimax` | |
| VAELoader ×2 | 映像 int8 / 音声 fp32 | 音声 VAE を忘れると無音になる |
| MiniMaxH3ImageToVideo | first_frame **未接続** | 未接続＝純テキスト生成（T2V） |
| KSamplerSelect | `res_multistep` | |
| BasicScheduler | `simple`, steps **20**, denoise 1.0 | |
| CreateVideo | fps 24.0, audio を接続 | 音声トラックはここで mux される |
| SaveVideo | format `mp4` | filename_prefix で出力先サブフォルダ指定可 |

解像度は 768×512 で固定検証した（モデルのネイティブは短辺 768 基準）。

## 5. 監視（VRAM と進捗）

```bash
scripts/vram_monitor.sh ./run-output 2 &   # 2秒間隔でサンプリング
# ... 生成 ...
touch run-output/vram_stop                  # モニター停止
cat run-output/vram_peak.txt                # ピーク使用量 (MiB)
```

- サンプリング中は VRAM が 7.5GB 前後で張り付くのが正常（8GB 中ほぼ満杯）
- 進捗は ComfyUI 側ログのステップ表示か、`/history` の応答有無で見る

## 6. 出力の回収

生成物は `<COMFYUI_DIR>/output/<filename_prefix>_00001_.mp4` の形で書かれる。
検証では GPU ホスト →（LAN 直結）→ 踏み台 → 運用ホストの順に転送した。
一般には次の形で足りる：

```bash
scp <JUMP_HOST>経由で <USER>@<GPU_HOST>:<COMFYUI_DIR>/output/.../xxx.mp4 ./
```

回収後はバイト数を原本と突き合わせると転送欠けを検出できる
（実測品：5秒版 491,656 B（実写）/ 1,037,539 B（アニメ）、15秒版 1,519,802 B）。

## 7. プロンプトの書き方

実測で効いた型は「画風 → 場面 → 被写体の動き → 台詞 → 音声の指示」の順。

- 画風は先頭に置く：`Japanese anime style, cel shaded:` / `Japanese TV anime style, Kadokawa anime look, bright slice-of-life comedy.`
- 実写寄りにしたい場合は `cinematic, smooth motion` のように質感と動きを書く
- **日本語台詞の指定方法**（15秒版で使用）：
  1. 台詞は文中に `「...」` でインラインに書く
  2. 直前に「誰が・どう言うか」を英語で置く（例：`She whispers excitedly in Japanese:` / `saying cheerfully in Japanese:` / `then sighs in Japanese:`）
  3. 最後に音声全体への指示を置く（例：`All dialogue spoken in Japanese by young female voices.`）
  4. 台詞は1本あたり15秒で3本程度が上限の目安。それ以上は詰め込みすぎになる
- ネガティブプロンプトは使わない構成（CFG 蒸留系のため、ワークフローに negative 側はない）

全文は `examples/` の3ファイルを参照。

### length の決め方

- fps は 24 固定。`length` はフレーム数で、秒数 ≒ length / 24
- 実測：124 → 5.17 秒、361 → 15.08 秒
- モデルの生成範囲は 4〜15 秒級。361 が受理され OOM もなかった
- **長くしてもピーク VRAM はほぼ増えない**（7.54→7.58GB）。増えるのは時間だけ、
  しかも非線形（長さ約2.9倍で時間は約4.6倍）。15秒級は「約22分」と見積もること

## 8. 後片付け（必須）

生成が終わったらモデルキャッシュを解放し、VRAM を他の作業に返す：

```bash
scripts/free_cache.sh            # POST /free {"unload_models":true,"free_memory":true}
nvidia-smi                       # 使用量が開始前水準（検証機では約720MiB）に戻ったことを確認
```

解放しないとキャッシュが VRAM を保持し続け、後続の GPU 作業（他モデルの推論など）が
メモリ不足で落ちる。検証機では実害が出た構成（別サービスが起動時 OOM ループ）があるため、
生成後の /free は省略しないこと。

## 9. 実測値（2026-11-19、検証機）

| プロンプト | length | 実秒数 | 所要時間 | ピークVRAM | 出力サイズ |
|---|---|---|---|---|---|
| スクーター・実写（examples/scooter_sunset.txt） | 124 | 5.17 秒 | 297.7 秒 | 7,538 MiB | 491,656 B |
| スクーター・アニメ（examples/scooter_sunset_anime.txt） | 124 | 5.17 秒 | 285.1 秒 | 7,571 MiB | 1,037,539 B |
| プリンコメディ・日本語台詞（examples/pudding_comedy_15s.txt） | 361 | 15.08 秒 | 1,330.3 秒 | 7,579 MiB | 1,519,802 B |

- 所要時間は「投入→完了確認」までの壁時計で、モデルロード・サンプリング・VAE デコード・保存を含む
- 出力はいずれも H.264 / 768×512 / 24fps ＋ AAC 音声トラック
- 3本とも1回目の投入で成功（再試行なし）

## 10. トラブルシューティング

### /free が HTTP 500 になる（SSH 越しで JSON が壊れる）
入れ子 SSH のクォート処理で JSON ボディが崩れることがある（実測で発生）。
**ボディはファイルに書いて `--data-binary @file` で送る**（`scripts/free_cache.sh` はこの方式）。
インラインの `-d '{...}'` は多段 SSH では使わない。

### VRAM モニターのプロセス探索で自分にマッチする
`pgrep -f vram_monitor.sh` は、コマンドラインに同じ文字列を含む自分の
grep/pgrep 自身にもマッチし、監視ループが残留することがある（実測で発生）。
探索パターンは `pgrep -f 'vram_monitor[.]sh'` のようにブラケットで1文字逃がす。
停止は探索して kill ではなく `vram_stop` ファイルで行うのが確実。

### シェルの `&` 連結で cd が効かず未投入になる
SSH 越しの一行コマンドで `cd ... & python ...` のような連結をすると
cd が別プロセスになり、想定と違うディレクトリで実行される（実測で発生）。
スクリプトやワークフローは**絶対パス指定**で起動する。

### int8_convrot が読み込めない / 落ちる
PyTorch が CUDA 13 ビルドでない環境では int8 convrot 系が使えない。
その場合は Comfy-Org 配布の `fp8_scaled` 系ファイルに差し替える（ワークフロー内の
ファイル名3箇所＋VAE 名を変更）。

### 生成が極端に遅い
- `--lowvram` では律速がメモリ転送になる。VRAM に乗り切る大きさの GPU では
  同じ設定でも大幅に速くなる（本書の数値は 8GB 級での実測であり上限ではない）
- 初回生成はモデルのロードとステージングを含むため、2回目以降より遅い

### 音声が出ない
- 音声 VAE の VAELoader と、CreateVideo への audio 接続の両方があるか確認する
- `/free` 直後の再生成では音声 VAE の再ロードに時間がかかることがある（失敗ではない）
