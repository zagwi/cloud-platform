import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import path from 'path'

export default defineConfig({
  root: path.resolve(__dirname, 'client'),
  plugins: [react()],
  resolve: {
    alias: { '@': path.resolve(__dirname, 'client/src') },
  },
  server: {
    port: 5173,
    // 开发期把 /api 代理到 Express 后端
    proxy: { '/api': 'http://localhost:8787' },
  },
  build: {
    outDir: path.resolve(__dirname, 'dist'),
    emptyOutDir: true,
  },
})
