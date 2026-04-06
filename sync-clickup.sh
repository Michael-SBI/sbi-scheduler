#!/bin/bash
# Sync ClickUp projects and service tasks into Supabase
# Run manually or on a schedule to keep the scheduler's project list current.
# Requires: CLICKUP_API_TOKEN env var, curl, node (for JSON processing)

set -euo pipefail

SUPABASE_URL="https://qocnejikjshiaxisutqg.supabase.co"
SUPABASE_KEY="sb_publishable_cl5xZQRnumEqsJvYLX84FA_VLOq3ZvI"
CLICKUP_TOKEN="${CLICKUP_API_TOKEN:?Set CLICKUP_API_TOKEN env var}"
SPACE_ID="54603442"
SERVICE_LIST_ID="900301346671"

echo "=== Syncing ClickUp → Supabase ==="

# 1. Fetch ClickUp project folders
echo "Fetching ClickUp projects..."
FOLDERS_JSON=$(curl -s "https://api.clickup.com/api/v2/space/${SPACE_ID}/folder?archived=false" \
  -H "Authorization: ${CLICKUP_TOKEN}")

# Extract folder names, skip template folders
node -e "
const data = JSON.parse(process.argv[1]);
const folders = (data.folders || [])
  .filter(f => !f.name.includes('TEMPLATE') && !f.name.includes('SHARED SCHEDULE'))
  .map(f => ({name: f.name, clickup_folder_id: f.id}));
console.log(JSON.stringify(folders));
" "$FOLDERS_JSON" > /tmp/clickup_projects.json

PROJECT_COUNT=$(node -e "console.log(JSON.parse(require('fs').readFileSync('/tmp/clickup_projects.json','utf8')).length)")
echo "  Found ${PROJECT_COUNT} projects"

# Upsert projects into Supabase (match on name)
node -e "
const fs = require('fs');
const projects = JSON.parse(fs.readFileSync('/tmp/clickup_projects.json','utf8'));
const url = '${SUPABASE_URL}/rest/v1/projects';
const headers = {
  'apikey': '${SUPABASE_KEY}',
  'Authorization': 'Bearer ${SUPABASE_KEY}',
  'Content-Type': 'application/json',
  'Prefer': 'return=representation,resolution=merge-duplicates'
};
(async () => {
  for (const p of projects) {
    const resp = await fetch(url + '?on_conflict=name', {
      method: 'POST', headers, body: JSON.stringify(p)
    });
    if (!resp.ok) {
      // If conflict on name doesn't work, try update
      const existing = await fetch(url + '?name=eq.' + encodeURIComponent(p.name), {headers}).then(r=>r.json());
      if (existing.length === 0) {
        await fetch(url, {method:'POST', headers, body: JSON.stringify(p)});
      }
    }
  }
  console.log('  Projects synced to Supabase');
})();
"

# 2. Fetch ClickUp service tasks
echo "Fetching ClickUp service tasks..."
TASKS_JSON=$(curl -s "https://api.clickup.com/api/v2/list/${SERVICE_LIST_ID}/task?archived=false&subtasks=false" \
  -H "Authorization: ${CLICKUP_TOKEN}")

node -e "
const data = JSON.parse(process.argv[1]);
const tasks = (data.tasks || []).map(t => ({
  name: t.name,
  clickup_task_id: t.id,
  clickup_task_url: 'https://app.clickup.com/t/' + t.id
}));
console.log(JSON.stringify(tasks));
" "$TASKS_JSON" > /tmp/clickup_services.json

SERVICE_COUNT=$(node -e "console.log(JSON.parse(require('fs').readFileSync('/tmp/clickup_services.json','utf8')).length)")
echo "  Found ${SERVICE_COUNT} service tasks"

# Upsert service tasks into Supabase
node -e "
const fs = require('fs');
const tasks = JSON.parse(fs.readFileSync('/tmp/clickup_services.json','utf8'));
const url = '${SUPABASE_URL}/rest/v1/service_tasks';
const headers = {
  'apikey': '${SUPABASE_KEY}',
  'Authorization': 'Bearer ${SUPABASE_KEY}',
  'Content-Type': 'application/json',
  'Prefer': 'return=representation,resolution=merge-duplicates'
};
(async () => {
  for (const t of tasks) {
    const resp = await fetch(url + '?on_conflict=clickup_task_id', {
      method: 'POST', headers, body: JSON.stringify(t)
    });
    if (!resp.ok) {
      const existing = await fetch(url + '?name=eq.' + encodeURIComponent(t.name), {headers}).then(r=>r.json());
      if (existing.length === 0) {
        await fetch(url, {method:'POST', headers, body: JSON.stringify(t)});
      }
    }
  }
  console.log('  Service tasks synced to Supabase');
})();
"

# Cleanup
rm -f /tmp/clickup_projects.json /tmp/clickup_services.json

echo "=== Sync complete ==="
