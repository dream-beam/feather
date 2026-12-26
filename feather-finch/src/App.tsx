import { lazy, Suspense } from 'react';
import { FinchAppLayout, type RouteItem } from '@blueskyproject/finch';
import { Browsers, DeviceMobile, Joystick } from '@phosphor-icons/react';
import WorkbenchTab from './pages/WorkbenchTab';
import MedmTab from './pages/MedmTab';
import PhoneSimpleTab from './pages/PhoneSimpleTab';

// Loaded on demand: it brings in three.js.
const BeamlineTab = lazy(() => import('./pages/BeamlineTab'));

export default function App() {
  const routes: RouteItem[] = [
    {
      path: '/',
      label: 'Optics Control',
      icon: <Joystick size={28} />,
      showPageTitle: false,
      isBackgroundTransparent: true,
      tabs: [
        {
          path: 'workbench',
          label: 'Workbench (KBD + Camera)',
          element: <WorkbenchTab />,
          isBackgroundTransparent: true,
        },
        {
          path: 'medm',
          label: 'MEDM Screens',
          element: <MedmTab />,
          isBackgroundTransparent: true,
        },
        {
          path: 'mobile',
          label: 'Phone / Simple View',
          element: <PhoneSimpleTab />,
          isBackgroundTransparent: true,
        },
        {
          path: 'beamline',
          label: 'Beamline (3D)',
          element: (
            <Suspense fallback={<p className="p-4 text-sm">Loading beamline…</p>}>
              <BeamlineTab />
            </Suspense>
          ),
          isBackgroundTransparent: true,
        },
      ],
    },
    {
      path: '/medm-direct',
      label: 'MEDM Screens',
      icon: <Browsers size={28} />,
      element: <MedmTab />,
      isBackgroundTransparent: true,
    },
    {
      path: '/phone',
      label: 'Phone View',
      icon: <DeviceMobile size={28} />,
      element: <PhoneSimpleTab />,
      isBackgroundTransparent: true,
    },
  ];

  return (
    <FinchAppLayout
      routes={routes}
      headerTitle="Feather Finch — ALS-PSD"
    />
  );
}
