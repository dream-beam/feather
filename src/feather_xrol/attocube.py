import time
from ophyd import Device
from ophyd.status import DeviceStatus

PM_TO_MM = 1e-9

class AttocubeAxis(Device):

    def __init__(self, *args, hardware_interface, axis: int, **kwargs):
        super().__init__(*args, **kwargs)
        self._hw = hardware_interface
        self._axis = axis
        self._position_mm = None
        self._timestamp = None
        
    def trigger(self):
        status = DeviceStatus(self)
        try:
            error, value = self._hw.displacement.getAbsolutePosition(self._axis)
            if not error:
                self._position_mm = value * PM_TO_MM
                self._timestamp = time.time()
                status.set_finished()
            else:
                status.set_exception(Exception(f"Attocube error code: {error}"))
        except Exception as exc:
            status.set_exception(exc)
        return status

    def read(self):
        return {
            self.name: {
                "value": self._position_mm,
                "timestamp": self._timestamp,
            }
        }

    def describe(self):
        return {
            self.name: {
                "source": f"AttocubeIDS3010:axis{self._axis}",
                "dtype": "number",
                "shape": [],
                "units": "mm",
            }
        }

    @property
    def hints(self):
        return {"fields": [self.name]}
