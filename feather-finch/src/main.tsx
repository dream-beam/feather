import { createRoot } from 'react-dom/client';
import { BrowserRouter } from 'react-router';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { FinchConfigProvider } from '@blueskyproject/finch';
import '@blueskyproject/finch/style.css';
import './index.css';
import App from './App';
import { getOphydApiBaseUrl, getTiledApiBaseUrl } from './config';

const queryClient = new QueryClient();

createRoot(document.getElementById('root')!).render(
  <BrowserRouter>
    <QueryClientProvider client={queryClient}>
      <FinchConfigProvider
        config={{
          ophydApiUrl: getOphydApiBaseUrl(),
          tiledApiUrl: getTiledApiBaseUrl(),
        }}
      >
        <App />
      </FinchConfigProvider>
    </QueryClientProvider>
  </BrowserRouter>,
);
