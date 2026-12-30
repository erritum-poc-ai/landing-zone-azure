"""Azure Functions entry points for isolated daily backup scopes."""

import datetime
import os

import azure.functions as func

import job

app = func.FunctionApp()


# 16:30 UTC is 02:30 (standard) or 03:30 (daylight) in Sydney. Platform-owned
# workspaces run first; lower-trust and newly discovered workspaces cannot
# affect that invocation's completion evidence. Flex timers use UTC only.
@app.timer_trigger(schedule="0 30 16 * * *", arg_name="timer", use_monitor=True)
def platform_state_backup(timer: func.TimerRequest) -> None:
    job.run(os.environ, datetime.datetime.now(datetime.timezone.utc), "platform")


# The later invocation processes every workspace not explicitly assigned to
# the platform scope, including new workspaces pending an inventory update.
@app.timer_trigger(schedule="0 0 17 * * *", arg_name="timer", use_monitor=True)
def workload_state_backup(timer: func.TimerRequest) -> None:
    job.run(os.environ, datetime.datetime.now(datetime.timezone.utc), "workload")
