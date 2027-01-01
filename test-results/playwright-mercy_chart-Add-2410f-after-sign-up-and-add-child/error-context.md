# Instructions

- Following Playwright test failed.
- Explain why, be concise, respect Playwright best practices.
- Provide a snippet of code with the fix, if possible.

# Test info

- Name: playwright/mercy_chart.spec.js >> Add Child Flow Bug >> should show the created child on chart screen after sign up and add child
- Location: playwright/mercy_chart.spec.js:5:3

# Error details

```
Error: page.goto: net::ERR_EMPTY_RESPONSE at http://127.0.0.1:5353/
Call log:
  - navigating to "http://127.0.0.1:5353/", waiting until "load"

```

# Test source

```ts
  1   | const { test, expect } = require('@playwright/test');
  2   | 
  3   | // Test to reproduce the bug where child chart disappears after creating a child
  4   | test.describe('Add Child Flow Bug', () => {
  5   |   test('should show the created child on chart screen after sign up and add child', async ({ page, browserName, browser }) => {
  6   |     // 1. Navigate to the Flutter web app
> 7   |     await page.goto('http://127.0.0.1:5353');
      |                ^ Error: page.goto: net::ERR_EMPTY_RESPONSE at http://127.0.0.1:5353/
  8   |     await page.waitForLoadState('networkidle');
  9   |     console.log('1. On welcome/auth screen');
  10  |     
  11  |     // Wait a bit for auth screen to fully load
  12  |     await page.waitForTimeout(1000);
  13  |     
  14  |     // Sign up with test credentials
  15  |     await page.fill('input[name="email"]', 'testuser' + Date.now() + '@example.com');
  16  |     await page.fill('input[name="password"]', 'Test123!');
  17  |     await page.fill('input[name="confirm_password"]', 'Test123!');
  18  |     
  19  |     // Click Sign Up button
  20  |     const signUpButton = page.locator('button').filter({ hasText: /Sign Up/ });
  21  |     await signUpButton.click();
  22  |     
  23  |     // Click Create Account button
  24  |     await page.waitForTimeout(1000);
  25  |     
  26  |     const createAccountButton = page.locator('button').filter({ hasText: /Create Account/ });
  27  |     await createAccountButton.click();
  28  |     
  29  |     // Wait for auth to complete (navigate to home/welcome)
  30  |     await page.waitForTimeout(2000);
  31  |     
  32  |     // Check we're on welcome screen (should see "Mercy Chart" and "Welcome to Mercy Chart")
  33  |     const welcomeTitle = page.locator('h1, .title, [data-title]').first();
  34  |     if (await welcomeTitle.count() > 0) {
  35  |       console.log('2. On welcome screen after sign up');
  36  |     } else {
  37  |       console.log('2. Skipping welcome screen check');
  38  |     }
  39  |     
  40  |     // Find an element that takes us to add child
  41  |     const allButtons = await page.locator('button').all();
  42  |     let addChildButton = null;
  43  |     for (const btn of await allButtons.all()) {
  44  |       const text = await btn.textContent();
  45  |       if (text && (text.toLowerCase().includes('add') || text.toLowerCase().includes('new'))) {
  46  |         addChildButton = btn;
  47  |         break;
  48  |       }
  49  |     }
  50  |     
  51  |     if (addChildButton) {
  52  |       await addChildButton.click();
  53  |       console.log('3. Clicked Add Child button');
  54  |     } else {
  55  |       console.log('3. Looking for button in settings...');
  56  |       // Try settings icon
  57  |       const settingsIcon = page.locator('button[aria-label*="Add"]');
  58  |       if (await settingsIcon.count() > 0) {
  59  |         await settingsIcon.click();
  60  |         console.log('3. Clicked Add Child button (via settings)');
  61  |       }
  62  |     }
  63  |     
  64  |     await page.waitForTimeout(500);
  65  |     
  66  |     // 2. Fill in child details and create
  67  |     // Find any text input
  68  |     const textInputs = await page.locator('input').all();
  69  |     for (const input of await textInputs.all()) {
  70  |       const placeholder = await input.inputValue();
  71  |       if (placeholder && !input.isDisabled()) {
  72  |         await input.fill('Test Child ' + Date.now());
  73  |         console.log('4. Filled child name: Test Child', Date.now());
  74  |         break;
  75  |       }
  76  |     }
  77  |     
  78  |     // Find and click create button
  79  |     const buttons = await page.locator('button').all();
  80  |     const createBtn = await buttons.filter({ hasText: /Create/ });
  81  |     if (createBtn.count() > 0) {
  82  |       await createBtn.first().click();
  83  |       console.log('4. Clicked Create button');
  84  |     }
  85  |     
  86  |     // Wait for chart screen to appear
  87  |     await page.waitForTimeout(1000);
  88  |     console.log('5. Waiting for chart screen...');
  89  |     
  90  |     // Check we're on chart screen - look for X mark, boxes, or chart-related elements
  91  |     const chartElement = page.locator('.chart, .chart-screen, [data-chart], [class*="chart"]');
  92  |     const chartCount = await chartElement.count();
  93  |     
  94  |     console.log('6. Chart element count:', chartCount);
  95  |     
  96  |     // Also check for X marks specifically
  97  |     const xMarks = page.locator('.x-mark, [class*="x-mark"], [class*="X"], [class*="x"]');
  98  |     const xCount = await xMarks.count();
  99  |     console.log('7. X mark count:', xCount);
  100 |     
  101 |     // Check URL and title
  102 |     console.log('   Current URL:', page.url());
  103 |     console.log('   Current title:', await page.title());
  104 |     
  105 |     // Look for active child indicator
  106 |     const childIndicator = page.locator('text="Test Child"');
  107 |     const childFound = await childIndicator.count() > 0;
```