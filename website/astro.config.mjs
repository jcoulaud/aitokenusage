// @ts-check
import { defineConfig } from 'astro/config';

import tailwindcss from '@tailwindcss/vite';

// https://astro.build/config
export default defineConfig({
  site: 'https://aitokenusage.app',
  devToolbar: { enabled: false },
  vite: {
    plugins: [tailwindcss()],
    // The hero shows the app's own logos, from Resources/Logos.
    server: { fs: { allow: ['..'] } }
  }
});