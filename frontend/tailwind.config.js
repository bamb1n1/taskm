/** @type {import('tailwindcss').Config} */
export default {
  content: ['./index.html', './src/**/*.{ts,tsx}'],
  darkMode: 'class',
  theme: {
    extend: {
      fontFamily: {
        sans: [
          '-apple-system',
          'BlinkMacSystemFont',
          '"SF Pro Text"',
          '"SF Pro Display"',
          '"Segoe UI"',
          'Roboto',
          'Helvetica',
          'Arial',
          'sans-serif',
        ],
        mono: [
          '"SF Mono"',
          'ui-monospace',
          'SFMono-Regular',
          'Menlo',
          'Monaco',
          'Consolas',
          'monospace',
        ],
      },
      colors: {
        // Строгая монохромная база + один спокойный акцент в духе macOS
        accent: {
          DEFAULT: '#0071E3',
          hover: '#0062C4',
          dark: '#0A84FF',
          darkHover: '#3399FF',
        },
        surface: {
          light: '#FFFFFF',
          lightMuted: '#F5F5F7',
          lightSubtle: '#ECECEE',
          dark: '#1C1C1E',
          darkMuted: '#141416',
          darkSubtle: '#262629',
        },
      },
      boxShadow: {
        macos: '0 1px 2px rgba(0, 0, 0, 0.04), 0 4px 12px rgba(0, 0, 0, 0.05)',
        'macos-lg': '0 12px 36px rgba(0, 0, 0, 0.14), 0 2px 8px rgba(0, 0, 0, 0.06)',
      },
    },
  },
  plugins: [],
};
