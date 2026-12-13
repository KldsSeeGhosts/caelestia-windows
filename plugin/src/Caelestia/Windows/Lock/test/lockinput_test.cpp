#include <QtTest/QtTest>

#include "lockinput.hpp"

using namespace caelestia::shell::windows;

class LockInputTest: public QObject {
	Q_OBJECT

private slots:
	void swallowsWindowsKeys() {
		QVERIFY(lockInputShouldSwallow(VK_LWIN, false, false));
		QVERIFY(lockInputShouldSwallow(VK_RWIN, false, false));
		QVERIFY(lockInputShouldSwallow(VK_LWIN, true, true));
	}

	void swallowsTaskAndWindowSwitching() {
		QVERIFY(lockInputShouldSwallow(VK_TAB, false, true));
		QVERIFY(lockInputShouldSwallow(VK_ESCAPE, false, true));
		QVERIFY(lockInputShouldSwallow(VK_F4, false, true));
		QVERIFY(lockInputShouldSwallow(VK_ESCAPE, true, false));
		QVERIFY(lockInputShouldSwallow(VK_ESCAPE, true, true));
	}

	void preservesOrdinaryTyping() {
		for (int vk = 'A'; vk <= 'Z'; ++vk) QVERIFY(!lockInputShouldSwallow(vk, false, false));
		for (int vk = '0'; vk <= '9'; ++vk) QVERIFY(!lockInputShouldSwallow(vk, false, false));
		QVERIFY(!lockInputShouldSwallow(VK_BACK, false, false));
		QVERIFY(!lockInputShouldSwallow(VK_RETURN, false, false));
		QVERIFY(!lockInputShouldSwallow(VK_DELETE, false, false));
		QVERIFY(!lockInputShouldSwallow(VK_TAB, false, false));
		QVERIFY(!lockInputShouldSwallow(VK_ESCAPE, false, false));
		QVERIFY(!lockInputShouldSwallow(VK_F4, false, false));
	}
};

QTEST_APPLESS_MAIN(LockInputTest)
#include "lockinput_test.moc"
