# iroh is called through JNA, which looks up these classes, their fields and methods by name.
-keep class com.sun.jna.** { *; }
-keep class computer.iroh.** { *; }
-dontwarn java.awt.**
