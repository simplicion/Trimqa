# Trimqa Isolated 2D Render Worker

Runs headless **Claude Code (`claude`)** and **Google Antigravity (`agy`)** CLI agents inside ephemeral `--rm --read-only --cap-drop=ALL` Docker containers to build 2D animated videos and upload them to Cloudflare R2.

## Quick Deploy on a New AWS Account (4 vCPU / 8 GB RAM Spot)

1. Switch AWS CLI to your target AWS account (`aws configure` or `AWS_PROFILE=...`).
2. Launch the Spot EC2 node (`~45-58 USD/mo`):
   ```bash
   AWS_REGION=us-east-1 KEY_NAME=<key-pair> SECURITY_GROUP_ID=<sg-id> \
     bash services/render-worker/scripts/launch-aws-spot.sh
   ```
3. Ensure RDS port `5432` allows connections from this worker's IP / security group.
4. Set `RENDER_WORKER_HOST` (and `RENDER_WORKER_SSH_KEY` if different from `EC2_SSH_KEY`) in GitHub Repository Secrets.
5. Copy `DATABASE_URL` and `R2_*` / `CLOUDFLARE_R2_*` into `/home/ubuntu/180socialstudio/apps/backend/.env` on the worker, then trigger the **`Deploy 2D Render Worker to AWS EC2`** workflow in GitHub Actions (or run `bash services/render-worker/scripts/bootstrap-worker.sh`).
6. Verify readiness via `GET https://api.180workspace.com/api/v1/video-agent/system-health`.
