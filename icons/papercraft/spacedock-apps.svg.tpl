<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
  <title>Apps</title>
  <desc>The dock's apps button: a three by three grid of rounded squares in the main color, each with a hard shadow, drawn like the set's Tailscale mark.</desc>
  <defs>
    <linearGradient id="main" x1="0" y1="0" x2="1" y2="1">
      <stop stop-color="{{ icon_main }}"/>
      <stop offset="1" stop-color="{{ icon_main_end }}"/>
    </linearGradient>
    <g id="grid">
      <rect x="1.1" y="1.1" width="6.2" height="6.2" rx="1.5"/>
      <rect x="8.9" y="1.1" width="6.2" height="6.2" rx="1.5"/>
      <rect x="16.7" y="1.1" width="6.2" height="6.2" rx="1.5"/>
      <rect x="1.1" y="8.9" width="6.2" height="6.2" rx="1.5"/>
      <rect x="8.9" y="8.9" width="6.2" height="6.2" rx="1.5"/>
      <rect x="16.7" y="8.9" width="6.2" height="6.2" rx="1.5"/>
      <rect x="1.1" y="16.7" width="6.2" height="6.2" rx="1.5"/>
      <rect x="8.9" y="16.7" width="6.2" height="6.2" rx="1.5"/>
      <rect x="16.7" y="16.7" width="6.2" height="6.2" rx="1.5"/>
    </g>
  </defs>
  <g transform="translate(256 256) scale(1.2) translate(-256 -256)">
    <g transform="translate(88 88) scale(14)">
      <use href="#grid" fill="{{ icon_shadow }}" transform="translate(0 .6)"/>
      <use href="#grid" fill="url(#main)"/>
    </g>
  </g>
</svg>
