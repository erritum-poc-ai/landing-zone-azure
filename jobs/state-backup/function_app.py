"""Azure Functions entry point: one daily timer."""

import datetime
import os

import azure.functions as func

import job

app = func.FunctionApp()


# 16:30 UTC is 02:30 (standard) or 03:30 (daylight) in Sydney. Flex Consumption
# runs timers in UTC only.
@app.timer_trigger(schedule="0 30 16 * * *", arg_name="timer", use_monitor=True)
def state_backup(timer: func.TimerRequest) -> None:
    job.run(os.environ, datetime.datetime.now(datetime.timezone.utc))
