import { useEffect, useState } from 'react';

export interface MotorCatalogEntry {
  id: string;
  label: string;
  pv: string;
  prefix: string;
  motor: string;
  stopPv: string;
  allStopPv: string;
}

export interface CameraCatalogEntry {
  id: string;
  label: string;
  prefix: string;
  imagePv: string;
}

export interface DeviceCatalog {
  motors: MotorCatalogEntry[];
  cameras: CameraCatalogEntry[];
}

/**
 * Resolve backend URL dynamically from current browser hostname so the GUI works
 * both on `http://localhost:5173` and on a phone/tablet over LAN (`http://<ip>:5173`).
 */
export function getOphydApiBaseUrl(): string {
  const envUrl = import.meta.env.VITE_OPHYD_API_URL as string | undefined;
  if (envUrl && envUrl.trim().length > 0) {
    return envUrl.trim().replace(/\/+$/, '');
  }
  const host = typeof window !== 'undefined' ? window.location.hostname || 'localhost' : 'localhost';
  return `http://${host}:8001/api/v1`;
}

export function getOphydWsBaseUrl(): string {
  return getOphydApiBaseUrl().replace(/^http/, 'ws');
}

export function getTiledApiBaseUrl(): string {
  const envUrl = import.meta.env.VITE_TILED_API_URL as string | undefined;
  if (envUrl && envUrl.trim().length > 0) {
    return envUrl.trim().replace(/\/+$/, '');
  }
  const host = typeof window !== 'undefined' ? window.location.hostname || 'localhost' : 'localhost';
  return `http://${host}:8000/api/v1`;
}

export const DEFAULT_CATALOG: DeviceCatalog = {
  motors: [
    {
      id: 'thorlabs_kbd28253462',
      label: 'Thorlabs KBD101 (ALSPSD:KBD28253462:motor1)',
      pv: 'ALSPSD:KBD28253462:motor1',
      prefix: 'ALSPSD:KBD28253462:',
      motor: 'motor1',
      stopPv: 'ALSPSD:KBD28253462:motor1.STOP',
      allStopPv: 'ALSPSD:KBD28253462:allstop',
    },
    {
      id: 'thorlabs_kim74000952',
      label: 'Thorlabs APT KIM (ALSPSD:KIM74000952:motor1)',
      pv: 'ALSPSD:KIM74000952:motor1',
      prefix: 'ALSPSD:KIM74000952:',
      motor: 'motor1',
      stopPv: 'ALSPSD:KIM74000952:motor1.STOP',
      allStopPv: 'ALSPSD:KIM74000952:allstop',
    },
  ],
  cameras: [
    {
      id: 'basler_162',
      label: 'Basler 162 — acA5472-5gm (ALSPSD:BASLER162)',
      prefix: 'ALSPSD:BASLER162',
      imagePv: 'ALSPSD:BASLER162:image1:ArrayData',
    },
  ],
};

export function useDeviceCatalog(): DeviceCatalog {
  const [catalog, setCatalog] = useState<DeviceCatalog>(DEFAULT_CATALOG);

  useEffect(() => {
    let cancelled = false;
    fetch(`${getOphydApiBaseUrl()}/devices/catalog`)
      .then((res) => (res.ok ? res.json() : null))
      .then((data: DeviceCatalog | null) => {
        if (!cancelled && data && Array.isArray(data.motors) && Array.isArray(data.cameras)) {
          setCatalog({
            motors: data.motors.length > 0 ? data.motors : DEFAULT_CATALOG.motors,
            cameras: data.cameras.length > 0 ? data.cameras : DEFAULT_CATALOG.cameras,
          });
        }
      })
      .catch(() => {
        // Keep fallback defaults if backend catalog fetch is temporarily unavailable
      });
    return () => {
      cancelled = true;
    };
  }, []);

  return catalog;
}

/**
 * AreaDetector settings tailored to ALS-PSD Basler (ADAravis / ADGenICam) IOCs
 * for Finch's `<CameraContainer />`.
 */
export const BASLER_CAMERA_SETTINGS = [
  {
    title: 'Acquisition Settings',
    icon: null,
    prefix: 'cam1',
    inputs: [
      {
        suffix: 'ImageMode',
        label: 'Image Mode',
        type: 'enum' as const,
        enums: ['Single', 'Multiple', 'Continuous'],
      },
      {
        suffix: 'AcquireTime',
        label: 'Exposure (s)',
        type: 'float' as const,
        min: 0.00002,
        max: 10,
      },
      {
        suffix: 'AcquirePeriod',
        label: 'Period (s)',
        type: 'float' as const,
        min: 0.01,
        max: 10,
      },
      {
        suffix: 'Gain',
        label: 'Gain (dB)',
        type: 'float' as const,
        min: 0,
        max: 36,
      },
      {
        suffix: 'DataType',
        label: 'Data Type',
        type: 'enum' as const,
        enums: ['Int8', 'UInt8', 'Int16', 'UInt16'],
      },
      {
        suffix: 'ColorMode',
        label: 'Color Mode',
        type: 'enum' as const,
        enums: ['Mono', 'RGB1', 'RGB2', 'RGB3'],
      },
    ],
  },
  {
    title: 'Sensor ROI & Binning',
    icon: null,
    prefix: 'cam1',
    inputs: [
      {
        suffix: 'BinX',
        label: 'Bin X',
        type: 'integer' as const,
        min: 1,
        max: 4,
      },
      {
        suffix: 'BinY',
        label: 'Bin Y',
        type: 'integer' as const,
        min: 1,
        max: 4,
      },
      {
        suffix: 'SizeX',
        label: 'Size X (px)',
        type: 'integer' as const,
        min: 64,
        max: 5484,
      },
      {
        suffix: 'SizeY',
        label: 'Size Y (px)',
        type: 'integer' as const,
        min: 64,
        max: 3660,
      },
    ],
  },
  {
    title: 'Array Callbacks',
    icon: null,
    prefix: null,
    inputs: [
      {
        suffix: 'cam1:ArrayCallbacks',
        label: 'Camera Callbacks',
        type: 'enum' as const,
        enums: ['Disable', 'Enable'],
      },
      {
        suffix: 'image1:EnableCallbacks',
        label: 'Image1 Plugin',
        type: 'enum' as const,
        enums: ['Disable', 'Enable'],
      },
    ],
  },
];
