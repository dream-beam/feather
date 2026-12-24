import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const argsFillPatch = path.resolve(__dirname, 'src/patches/ArgsFill.ts');
const fetchFilePatch = path.resolve(__dirname, 'src/patches/fetchFile.ts');

export default defineConfig({
  plugins: [
    {
      name: 'feather-finch-reactedm-patches',
      enforce: 'pre',
      resolveId(source, importer) {
        if (importer && importer.includes('@blueskyproject/finch')) {
          if (source.endsWith('ArgsFill.js') || source.endsWith('/ArgsFill')) {
            return argsFillPatch;
          }
          if (source.endsWith('fetchFile.js') || source.endsWith('/fetchFile')) {
            return fetchFilePatch;
          }
        }
        return null;
      },
    },
    react(),
  ],
  optimizeDeps: {
    include: ['classnames', 'react-tooltip', '@blueskyproject/finch'],
    esbuildOptions: {
      plugins: [
        {
          name: 'esbuild-feather-finch-reactedm-patches',
          setup(build) {
            build.onResolve({ filter: /ArgsFill(\.js)?$/ }, (args) => {
              if (args.importer.includes('@blueskyproject/finch')) {
                return { path: argsFillPatch };
              }
              return null;
            });
            build.onResolve({ filter: /fetchFile(\.js)?$/ }, (args) => {
              if (args.importer.includes('@blueskyproject/finch')) {
                return { path: fetchFilePatch };
              }
              return null;
            });
          },
        },
      ],
    },
  },
  server: {
    host: '0.0.0.0',
    port: 5173,
    allowedHosts: ['.lbl.gov', 'Tiled-alspsd', 'tiled-alspsd'],
  },
});
