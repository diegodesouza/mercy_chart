const { test, expect } = require('@playwright/test');

// Test to reproduce the bug where child chart disappears after creating a child
test.describe('Add Child Flow Bug', () => {
  test('should show the created child on chart screen after sign up and add child', async ({ page, browserName, browser }) => {
    // 1. Navigate to the Flutter web app
    await page.goto('http://127.0.0.1:5353');
    await page.waitForLoadState('networkidle');
    console.log('1. On welcome/auth screen');
    
    // Wait a bit for auth screen to fully load
    await page.waitForTimeout(1000);
    
    // Sign up with test credentials
    await page.fill('input[name="email"]', 'testuser' + Date.now() + '@example.com');
    await page.fill('input[name="password"]', 'Test123!');
    await page.fill('input[name="confirm_password"]', 'Test123!');
    
    // Click Sign Up button
    const signUpButton = page.locator('button').filter({ hasText: /Sign Up/ });
    await signUpButton.click();
    
    // Click Create Account button
    await page.waitForTimeout(1000);
    
    const createAccountButton = page.locator('button').filter({ hasText: /Create Account/ });
    await createAccountButton.click();
    
    // Wait for auth to complete (navigate to home/welcome)
    await page.waitForTimeout(2000);
    
    // Check we're on welcome screen (should see "Mercy Chart" and "Welcome to Mercy Chart")
    const welcomeTitle = page.locator('h1, .title, [data-title]').first();
    if (await welcomeTitle.count() > 0) {
      console.log('2. On welcome screen after sign up');
    } else {
      console.log('2. Skipping welcome screen check');
    }
    
    // Find an element that takes us to add child
    const allButtons = await page.locator('button').all();
    let addChildButton = null;
    for (const btn of await allButtons.all()) {
      const text = await btn.textContent();
      if (text && (text.toLowerCase().includes('add') || text.toLowerCase().includes('new'))) {
        addChildButton = btn;
        break;
      }
    }
    
    if (addChildButton) {
      await addChildButton.click();
      console.log('3. Clicked Add Child button');
    } else {
      console.log('3. Looking for button in settings...');
      // Try settings icon
      const settingsIcon = page.locator('button[aria-label*="Add"]');
      if (await settingsIcon.count() > 0) {
        await settingsIcon.click();
        console.log('3. Clicked Add Child button (via settings)');
      }
    }
    
    await page.waitForTimeout(500);
    
    // 2. Fill in child details and create
    // Find any text input
    const textInputs = await page.locator('input').all();
    for (const input of await textInputs.all()) {
      const placeholder = await input.inputValue();
      if (placeholder && !input.isDisabled()) {
        await input.fill('Test Child ' + Date.now());
        console.log('4. Filled child name: Test Child', Date.now());
        break;
      }
    }
    
    // Find and click create button
    const buttons = await page.locator('button').all();
    const createBtn = await buttons.filter({ hasText: /Create/ });
    if (createBtn.count() > 0) {
      await createBtn.first().click();
      console.log('4. Clicked Create button');
    }
    
    // Wait for chart screen to appear
    await page.waitForTimeout(1000);
    console.log('5. Waiting for chart screen...');
    
    // Check we're on chart screen - look for X mark, boxes, or chart-related elements
    const chartElement = page.locator('.chart, .chart-screen, [data-chart], [class*="chart"]');
    const chartCount = await chartElement.count();
    
    console.log('6. Chart element count:', chartCount);
    
    // Also check for X marks specifically
    const xMarks = page.locator('.x-mark, [class*="x-mark"], [class*="X"], [class*="x"]');
    const xCount = await xMarks.count();
    console.log('7. X mark count:', xCount);
    
    // Check URL and title
    console.log('   Current URL:', page.url());
    console.log('   Current title:', await page.title());
    
    // Look for active child indicator
    const childIndicator = page.locator('text="Test Child"');
    const childFound = await childIndicator.count() > 0;
    console.log('8. "Test Child" found:', childFound);
    
    if (chartCount > 0 || (childFound && xCount > 0)) {
      console.log('✓ Chart screen visible with child - bug appears to be FIXED');
      
      // Try to interact with the chart
      const placeXBtn = page.locator('button:has-text("Place X")');
      if (await placeXBtn.count() > 0) {
        await placeXBtn.first().click();
        console.log('9. Clicked Place X');
        
        await page.waitForTimeout(500);
        
        const newXCount = await xMarks.count();
        console.log('10. X count after placing:', newXCount);
        
        if (newXCount > 0) {
          console.log('✓ Successfully placed X on chart - FIX WORKS!');
        }
      }
    } else {
      console.log('✗ BUG: Chart screen not visible, child disappeared');
      console.log('   This indicates the bug where newly created child disappears');
      
      await page.screenshot({ 
        path: '/Users/teamdesouza/Documents/Code/mercy_chart/build/web/screenshots/bug_' + Date.now() + '.png' 
      });
      throw new Error('Bug: Child chart disappeared after creation');
    }
    
    console.log('Test completed successfully!');
  });
});
