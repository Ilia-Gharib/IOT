/** @type {import('tailwindcss').Config} */
export default {
  darkMode: 'class',
  content: ['./index.html', './src/**/*.{ts,tsx}'],
  theme: {
    extend: {
      colors: {
        ava: {
          bg: '#0D0F12',
          surface: '#141619',
          elevated: '#1B1E23',
          dim: '#0A0B0E',
          orange: '#FF8A00',
          amber: '#FF6B00',
          cyan: '#38BDF8',
          green: '#34D399',
          red: '#F87171',
          text: '#F5F5F7',
          muted: '#9A9AA6',
          subtle: '#646973',
        },
      },
      fontFamily: {
        sans: ['Vazirmatn', 'system-ui', '-apple-system', 'sans-serif'],
      },
      borderRadius: {
        card: '20px',
        icon: '12px',
        sheet: '24px',
      },
    },
  },
  plugins: [],
};
