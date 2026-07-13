from ophyd import Device, PVPositioner, EpicsSignal, EpicsSignalRO
from ophyd import Component as Cpt, FormattedComponent as FCpt

class HexapodAxis(PVPositioner):
    setpoint   = Cpt(EpicsSignal,   ':TARGET')
    readback   = Cpt(EpicsSignalRO, ':POSITION')
    done       = FCpt(EpicsSignalRO, '{self.parent.prefix}-alldone')
    done_value = 'done'
    high_limit = Cpt(EpicsSignalRO, ':HLM')
    low_limit  = Cpt(EpicsSignalRO, ':LLM')
    servo      = Cpt(EpicsSignal,   ':SERVO')
    rb_servo   = Cpt(EpicsSignalRO, ':RBSERVO')

class ALSHexapod(Device):
    """ALS XROL Hexapod — 6DOF (X, Y, Z, U, V, W)"""
    x = Cpt(HexapodAxis, '-X')
    y = Cpt(HexapodAxis, '-Y')
    z = Cpt(HexapodAxis, '-Z')
    u = Cpt(HexapodAxis, '-U')
    v = Cpt(HexapodAxis, '-V')
    w = Cpt(HexapodAxis, '-W')
    # Shared status / control
    alldone   = Cpt(EpicsSignalRO, '-alldone')
    allstop   = Cpt(EpicsSignal,   '-allstop')
    moving    = Cpt(EpicsSignalRO, '-moving')
    clear_err = Cpt(EpicsSignal,   '-CLEAR_ERR')
    last_err  = Cpt(EpicsSignalRO, '-LAST_ERR')
