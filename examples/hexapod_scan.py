from bluesky import RunEngine
from bluesky.callbacks.best_effort import BestEffortCallback
from bluesky.plans import scan
from feather_xrol.hexapod import ALSHexapod

# Instantiate
hexapod = ALSHexapod('ALS:XROL-HEX0', name='hexapod')

# RunEngine
RE = RunEngine({})

# Live view
bec = BestEffortCallback()
bec.disable_plots()
RE.subscribe(bec)

# Wait for connection
hexapod.wait_for_connection(timeout=10)

# Scan parameters
start_position = 0.0  # mm
end_position   = 5.0  # mm
num_steps      = 10

# Run the scan on X axis
RE(scan([hexapod.x], hexapod.x, start_position, end_position, num_steps))
