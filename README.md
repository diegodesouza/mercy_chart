# Mercy Chart 🎯

## Empowering Positive Parenting Through Technology

A cross-platform application designed to encourage children to listen, make good choices, and develop positive behavior habits. Based on a counseling concept developed by experienced counselors, the Mercy Chart provides a gentle yet effective framework for behavioral guidance.

---

## 🎯 Vision & Mission

### Vision
> To create a positive, non-punitive parenting tool that encourages children to make good choices through gentle guidance and consistent boundaries.

### Mission
To provide parents and caregivers with an accessible, engaging, and effective behavioral management system that:
- Reduces conflict between parents and children
- Encourages positive behavior without harsh punishment
- Builds strong parent-child relationships
- Teaches children accountability and consequence naturally

---

## 💫 Core Principles

### 1. Calm Parenting
- Don't respond with anger or upset to behavioral issues
- Place an X calmly and matter-of-factly  
- Focus on the behavior, not character

### 2. Consistent Boundaries
- Clear expectations: "3 Xs = No Prize"
- Apply consistently every time
- Rules don't change based on mood

### 3. Empowerment Through Choice
- Children understand they control outcomes
- Each choice matters and has consequences
- Builds responsibility and decision-making skills

### 4. Positive Focus
- The chart encourages earning rather than avoiding
- Celebrate successes, not just correct mistakes
- Maintain a positive atmosphere in the home


## 💡 The Concept

The Mercy Chart is a behavioral tracking tool that encourages:
1. **Listening** - Children are encouraged to listen to their caregivers
2. **Good Choices** - Children are guided to make positive decisions  
3. **Natural Consequences** - X marks represent missed opportunities, not punishment

### How It Works

```
┌─────────────────────────────────────────┐
│         🎁  PRIZE  EARNING AREA         │
│         ───────────────────────       │
│    X      X         X                   │
│   [Box] [Box]    [Box]                 │
└─────────────────────────────────────────┘
```

- **3 Boxes**: Each box represents a "chance" to earn the prize
- **Prize**: A visual representation of the reward children work toward
- **X Marks**: Placed when behavior doesn't meet expectations (don't get angry!)
- **Goal**: Avoid getting 3 X marks to earn the prize

### The Psychology Behind It

Based on counseling principles, the Mercy Chart operates on:
- **Positive Reinforcement** - Focus on earning rewards rather than avoiding punishment
- **Natural Consequences** - Missing out on a desired item (not punitive)
- **Consistency** - Clear boundaries with predictable outcomes
- **Empowerment** - Children understand they control their own behavior

---

## 📱 Platform Support

This Flutter application is designed to work across multiple platforms:

| Platform | Use Case | Display Considerations |
|----------|----------|------------------------|
| **Smart TV** | Large family viewing | Big, simple interface, voice navigation support |
| **Smart Refrigerator** | Quick access while cooking | Touch-friendly, high contrast, minimal text |
| **iOS Devices** | Detailed management | App store ready, full-featured experience |
| **Android Devices** | Portable tracking | Google Play ready, works offline |
| **Web** | Easy access from any browser | Responsive design for tablets/computers |

---

## ✨ Features (MVP & Future) - SKIP

### MVP Features (Phase 1) ✅
- [ ] Basic Mercy Chart interface with 3 boxes
- [ ] Prize display system
- [ ] X mark tracking and counting
- [ ] Reset functionality (daily/weekly)
- [ ] Child profile management
- [ ] Offline-first architecture
- [ ] Cross-platform compatibility

### Phase 2 Features 🚧
- [ ] Multiple prize configurations per child
- [ ] Customizable X mark styles/colors
- [ ] Parental controls and PIN protection
- [ ] Behavioral notes/comments per incident
- [ ] Progress history and analytics
- [ ] Family account sharing
- [ ] Notifications/reminders

### Phase 3 Features 🎯
- [ ] Integration with smart home devices
- [ ] Voice assistant compatibility (Alexa, Google Assistant)
- [ ] Calendar synchronization
- [ ] Reward marketplace/catalog
- [ ] Advanced analytics for behavioral patterns
- [ ] Multi-child family management
- [ ] Cloud backup and sync

---
---

## 🏗️ Technical Architecture

### Stack Overview
Flutter Application with Riverpod state management and Shared Preferences storage.

### Key Components

1. Chart State Management - Current X Count (0-3), Total Xs Placed, Reset Status
2. Child Profile - Name, Avatar Image, Prize Settings, Preferences
3. Prize Configuration - Name, Image URL, Category, Theme Color
4. Chart Display Widget - Renders 3 boxes with X count and prize display

### Project Structure
lib/
  ├── main.dart                 # App entry point
  ├── models/                   # Data models (child_profile, prize_config)
  ├── screens/                  # Screen widgets
  │   ├── chart_screen.dart
  │   ├── setup_screen.dart
  │   └── settings_screen.dart
  ├── widgets/                  # Reusable UI components
  │   ├── mercy_chart_widget.dart
  │   ├── x_mark_widget.dart
  │   └── prize_display.dart
  ├── services/                 # Business logic
  │   ├── chart_service.dart
  │   └── storage_service.dart
  └── theme/                   # App theming
      ├── app_theme.dart
      └── colors.dart
assets/
  ├── images/prizes/
  └── fonts/

### Design Principles
- Simplicity First: Keep the interface clean and intuitive
- Accessibility: Support for users of all ages and abilities
- Touch-Friendly: Appropriate hit areas for touch devices
- High Contrast: Clear distinction between X marks and background

### Installation

1. Clone the repository
cd mercy_chart
flutter pub get

2. Run on your platform
flutter run -d macos      # macOS
flutter run -d chrome     # Web browser
flutter run                # Mobile (iOS/Android)

## 📝 License
This project is open source and can be freely used, modified, and distributed.

## 🤝 Contributing

Contributions are welcome! To contribute:
1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Test on multiple platforms
5. Submit a pull request

## 📧 Contact

For questions, suggestions, or feedback:
- Developer: Your Name
- Concept Developer: Counselor (Name TBD)
