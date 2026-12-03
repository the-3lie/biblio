/** @type {import('tailwindcss').Config} */
export default {
  darkMode: 'class',
  content: ["./index.html", "./src/**/*.{js,jsx}"],
  theme: {
    extend: {
      colors: {
        // Charte IUA : clair = bleu ciel & blanc, sombre = bleu nuit & blanc.
        // Contrastes vérifiés (WCAG AA) : sky-brand sur blanc 4,9:1 ; texte navy sur bleu ciel 14:1.
        navy: {
          950: "#050F24",
          900: "#0A1A3A", // bleu nuit : surfaces du thème sombre
          800: "#0F2550",
          700: "#1A3768",
          600: "#2A4A80",
        },
        sky: {
          brand: "#0277B6", // bleu ciel soutenu : boutons, liens, élément actif
          deep: "#0369A1",
          pale: "#E6F4FD",
          light: "#38BDF8", // accent du thème sombre
          wash: "#F2F9FF", // fond de page du thème clair
        },
        // Gris légèrement teintés de bleu ciel pour un thème clair cohérent
        gray: {
          50: "#F2F9FF",
          100: "#E6F2FC",
          200: "#D7E8F5",
          300: "#BCD3E6",
          400: "#7C93AB",
          500: "#5B6B82",
          600: "#475569",
          700: "#334155",
          800: "#1E293B",
          900: "#0B1F44",
        },
        blue: {
          50: "#E6F4FD",
          100: "#CCE9FA",
          200: "#99D3F5",
          500: "#0EA5E9",
          600: "#0277B6",
          700: "#0369A1",
          800: "#075985",
        },
        iua: {
          blue: "#0277B6",
          "blue-dark": "#0369A1",
          "blue-light": "#E6F4FD",
          "blue-mid": "#CCE9FA",
          green: "#15803D",
          red: "#DC2626",
          amber: "#B45309",
        },
      },
      fontFamily: {
        display: ["\"Bricolage Grotesque Variable\"", "\"Inter Variable\"", "sans-serif"],
        body: ["\"Inter Variable\"", "Inter", "sans-serif"],
      },
      borderRadius: {
        "2xl": "1rem",
        "3xl": "1.5rem",
        "4xl": "2rem",
      },
      boxShadow: {
        "card": "0 1px 3px 0 rgba(0,0,0,0.08), 0 1px 2px -1px rgba(0,0,0,0.06)",
        "card-md": "0 4px 12px 0 rgba(0,0,0,0.08)",
        "glow": "0 10px 40px -10px rgba(2,119,182,0.5)",
        "lift": "0 20px 40px -18px rgba(16,27,51,0.35)",
      },
      transitionTimingFunction: {
        "out-expo": "cubic-bezier(0.16, 1, 0.3, 1)",
      },
      keyframes: {
        "fade-up": {
          "0%": { opacity: "0", transform: "translateY(18px)" },
          "100%": { opacity: "1", transform: "translateY(0)" },
        },
        "fade-in": { "0%": { opacity: "0" }, "100%": { opacity: "1" } },
        "scale-in": {
          "0%": { opacity: "0", transform: "scale(0.96)" },
          "100%": { opacity: "1", transform: "scale(1)" },
        },
        "slide-down": {
          "0%": { opacity: "0", transform: "translateY(-8px)" },
          "100%": { opacity: "1", transform: "translateY(0)" },
        },
        "toast-in": {
          "0%": { opacity: "0", transform: "translateX(24px) scale(0.98)" },
          "100%": { opacity: "1", transform: "translateX(0) scale(1)" },
        },
        float: {
          "0%, 100%": { transform: "translate3d(0,0,0)" },
          "50%": { transform: "translate3d(0,-14px,0)" },
        },
        "ken-burns": {
          "0%": { transform: "scale(1.02)" },
          "100%": { transform: "scale(1.12)" },
        },
        "gradient-x": {
          "0%, 100%": { backgroundPosition: "0% 50%" },
          "50%": { backgroundPosition: "100% 50%" },
        },
        shimmer: { "100%": { transform: "translateX(100%)" } },
      },
      animation: {
        "fade-up": "fade-up 0.7s cubic-bezier(0.16,1,0.3,1) both",
        "fade-in": "fade-in 0.5s ease-out both",
        "scale-in": "scale-in 0.35s cubic-bezier(0.16,1,0.3,1) both",
        "slide-down": "slide-down 0.25s ease-out both",
        "toast-in": "toast-in 0.4s cubic-bezier(0.16,1,0.3,1) both",
        float: "float 7s ease-in-out infinite",
        "float-slow": "float 11s ease-in-out infinite",
        "ken-burns": "ken-burns 22s ease-in-out infinite alternate",
        "gradient-x": "gradient-x 6s ease infinite",
      },
    },
  },
  plugins: [],
};
