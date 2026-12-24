# 카카오맵 Android SDK (kakao_map_sdk 플러그인 안내). 릴리스 빌드의 R8이 지도 클래스를 지우지 않게 한다.
-keep class com.kakao.vectormap.** { *; }
-keep interface com.kakao.vectormap.**
