#!/usr/bin/env node
const { execSync } = require('child_process');
execSync('powersync deploy service-config', { stdio: 'inherit', env: { ...process.env, NODE_OPTIONS: '--dns-result-order=ipv4first' } });
