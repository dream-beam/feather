import { getOphydApiBaseUrl } from '../config';

const GITHUB_BRANCH = 'main';
const UICache = new Map<string, string>();
const STORAGE_PREFIX = 'UI_file_';

/**
 * Enhanced UI screen loader for `@blueskyproject/finch` ReactEDM:
 *  1. In-memory session cache
 *  2. localStorage cache (`UI_file_<name>`)
 *  3. Local Feather-Finch backend (`/api/v1/adl/<name>`) serving local ~/epics/support ADL screens
 *  4. GitHub fallback (`als-computing/ReactEDM_ADL_files`, both root and `synapps/adls/`)
 */
export const fetchFile = async (
  fileName: string,
  owner: string,
  repo: string,
): Promise<string | null> => {
  const cleanName = fileName.split('/').pop() || fileName;

  if (UICache.has(fileName)) {
    return UICache.get(fileName)!;
  }
  if (UICache.has(cleanName)) {
    return UICache.get(cleanName)!;
  }

  for (const keyName of [fileName, cleanName]) {
    const cached = localStorage.getItem(`${STORAGE_PREFIX}${keyName}`);
    if (cached) {
      UICache.set(fileName, cached);
      return cached;
    }
  }

  const candidateUrls = [
    `${getOphydApiBaseUrl()}/adl/${encodeURIComponent(cleanName)}`,
    `https://raw.githubusercontent.com/${owner}/${repo}/${GITHUB_BRANCH}/${cleanName}`,
    `https://raw.githubusercontent.com/${owner}/${repo}/${GITHUB_BRANCH}/synapps/adls/${cleanName}`,
  ];

  for (const url of candidateUrls) {
    try {
      const response = await fetch(url);
      if (!response.ok) continue;
      const content = await response.text();
      if (!content || content.trim().length === 0) continue;

      UICache.set(fileName, content);
      UICache.set(cleanName, content);
      try {
        localStorage.setItem(`${STORAGE_PREFIX}${cleanName}`, content);
      } catch {
        // Ignore localStorage quota limits
      }
      return content;
    } catch {
      continue;
    }
  }

  console.error(`Failed to load MEDM/Bob screen: ${fileName}`);
  return null;
};

export const clearUICache = () => {
  const keysToRemove: string[] = [];
  for (let i = 0; i < localStorage.length; i++) {
    const key = localStorage.key(i);
    if (key && key.startsWith(STORAGE_PREFIX)) {
      keysToRemove.push(key);
    }
  }
  keysToRemove.forEach((key) => localStorage.removeItem(key));
  UICache.clear();
};
