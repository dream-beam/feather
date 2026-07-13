from feather_xrol.attocube import AttocubeAxis
from feather_xrol.ids_api.SEN import Device as AttocubeIDS3010

# Connection settings
IP_ADDRESS = "192.168.10.81"

def create_attocube_device(name="atto_3", axis=2):
    ids3010 = AttocubeIDS3010(IP_ADDRESS)
    ids3010.connect()
    return AttocubeAxis(name, hardware_interface=ids3010, axis=axis), ids3010

if __name__ == "__main__":
    device, hw = create_attocube_device()
    try:
        device.trigger()
        print(f"Attocube axis {device._axis}: {device.read()}")
    finally:
        hw.close()
