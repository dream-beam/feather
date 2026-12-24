import { FinchAppLayout, type RouteItem } from '@blueskyproject/finch';
import { Browsers, DeviceMobile, Joystick } from '@phosphor-icons/react';
import WorkbenchTab from './pages/WorkbenchTab';
import MedmTab from './pages/MedmTab';
import PhoneSimpleTab from './pages/PhoneSimpleTab';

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
