
{{- define "hpa-scaling-cronjob.script" -}}
import json
{{- if .Values.timeZone }}
from datetime import datetime
from zoneinfo import ZoneInfo

TZ = ZoneInfo({{ .Values.timeZone | quote }})
{{- else }}
from datetime import datetime, timezone

TZ = timezone.utc
{{- end }}

OUTPUT = "/output/patch.json"
REF = {{ .Values.scalingParameters | toJson }}


def minutes_of_day(value: str) -> int:
    hours, minutes = value.split(":")
    return (int(hours) * 60) + int(minutes)


def select(now_minutes: int) -> dict:
    # REF ascends by time (enforced at render time), so the last entry at or
    # before now wins. Before the first entry the day wraps to the last one.
    for entry in reversed(REF):
        if now_minutes >= minutes_of_day(entry["time"]):
            return entry
    return REF[-1]


now = datetime.now(TZ)
entry = select((now.hour * 60) + now.minute)
patch = {"spec": {"minReplicas": entry["minReplicas"], "maxReplicas": entry["maxReplicas"]}}
print(f"now={now.isoformat()} selected={entry} patch={patch}")
with open(OUTPUT, "w") as f:
    json.dump(patch, f)
{{- end }}
