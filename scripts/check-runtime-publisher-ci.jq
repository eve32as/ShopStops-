# GitHub limits filtered run searches to 1000 results; fail closed above that.
if length == 0 or .[0].total_count > 1000 then false
else
  [.[].workflow_runs[]] |
  if length == 0 then false
  else
    sort_by(.created_at, .id) | last |
    (.head_sha == $sha and .head_branch == "main" and .event == "push" and
     .status == "completed" and .conclusion == "success")
  end
end