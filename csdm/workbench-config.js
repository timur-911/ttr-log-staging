// Where the workbench finds the database. Empty on this staging site, which
// has no backend: the page says so and does nothing. Filled at deployment
// with the project URL and its public (anon) key — never a service key.
window.TTR_WORKBENCH_CONFIG = Object.freeze({ url: '', anonKey: '', functionsUrl: '' });
