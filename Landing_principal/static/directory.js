document.addEventListener('DOMContentLoaded', () => {
  const directory = document.getElementById('acciones');
  if (!directory) return;
  const links = [...directory.querySelectorAll('.custom-actions-grid > a.custom-action-button')];
  const grid = directory.querySelector('.custom-actions-grid');
  const search = document.getElementById('directory-search');
  const category = document.getElementById('directory-category');
  const favoritesButton = document.getElementById('directory-favorites');
  const count = document.getElementById('directory-count');
  const normalize = value => value.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  let favorites = [];
  try { favorites = JSON.parse(localStorage.getItem('claro-directory-favorites') || '[]'); } catch (_) { /* Storage may be unavailable. */ }
  if (!Array.isArray(favorites)) favorites = [];
  let favoritesOnly = false;
  const classify = name => {
    const text = normalize(name);
    if (/asistencia|clave|success|buscar persona|ingresos|carso/.test(text)) return 'personas';
    if (/financiero|capex|provisiones|ariba|sovos|facturacion|nintex|paperless|pedidos/.test(text)) return 'finanzas';
    if (/siop|siac|reclamo|activaciones|bcip/.test(text)) return 'operaciones';
    return 'soporte';
  };
  const items = links.map(link => {
    const name = link.querySelector('p')?.textContent.trim() || link.textContent.trim();
    const row = document.createElement('div');
    row.className = 'directory-item';
    row.dataset.category = classify(name);
    const star = document.createElement('button');
    star.type = 'button';
    star.className = 'directory-star';
    star.setAttribute('aria-label', `Agregar ${name} a favoritos`);
    const key = link.href;
    const updateStar = () => {
      const selected = favorites.includes(key);
      star.textContent = selected ? '★' : '☆';
      star.setAttribute('aria-pressed', String(selected));
      star.setAttribute('aria-label', `${selected ? 'Quitar' : 'Agregar'} ${name} ${selected ? 'de' : 'a'} favoritos`);
    };
    updateStar();
    star.addEventListener('click', () => {
      favorites = favorites.includes(key) ? favorites.filter(item => item !== key) : [...favorites, key];
      try { localStorage.setItem('claro-directory-favorites', JSON.stringify(favorites)); } catch (_) { /* Keep favorites for this session. */ }
      updateStar();
      filter();
    });
    link.rel = 'noopener noreferrer';
    grid.append(row);
    row.append(link, star);
    return { row, name: normalize(name), key };
  });
  const filter = () => {
    const query = normalize(search.value.trim());
    const selectedCategory = category.value;
    let visible = 0;
    items.forEach(({ row, name, key }) => {
      const show = name.includes(query) && (selectedCategory === 'all' || row.dataset.category === selectedCategory) && (!favoritesOnly || favorites.includes(key));
      row.hidden = !show;
      if (show) visible += 1;
    });
    count.textContent = `${visible} ${visible === 1 ? 'herramienta' : 'herramientas'}`;
  };
  search.addEventListener('input', filter);
  category.addEventListener('change', filter);
  favoritesButton.addEventListener('click', () => {
    favoritesOnly = !favoritesOnly;
    favoritesButton.setAttribute('aria-pressed', String(favoritesOnly));
    filter();
  });
  filter();
});
