Param(
  [Parameter(ValueFromRemainingArguments=$true)]
  [string[]]$Args
)

docker compose run --rm `
  -e AWS_ACCESS_KEY_ID=test `
  -e AWS_SECRET_ACCESS_KEY=test `
  -e AWS_DEFAULT_REGION=us-east-1 `
  terraform terraform $Args
  