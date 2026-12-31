"""USB vendor profiles. Paths are relative to each storage volume."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Profile:
    name: str
    camera: str = "DCIM/Camera"
    screenshots: str = "Pictures/Screenshots"


GENERIC = Profile("Android")
SAMSUNG = Profile("Galaxy", screenshots="DCIM/Screenshots")
VENDORS = {0x04E8: SAMSUNG}
