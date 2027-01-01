Name:           finderbreck
Version:        %{app_version}
Release:        1%{?dist}
Summary:        File browser with two panes, tabs and server connections
License:        LicenseRef-proprietary
URL:            https://finderbreck.app
Source0:        finderbreck-%{version}.tar.gz
BuildArch:      noarch
BuildRequires:  python3-devel desktop-file-utils libappstream-glib
# For the tests
BuildRequires:  dbus-daemon gvfs python3-gobject gtk4
Requires:       python3 python3-gobject python3-cairo
Requires:       gtk4 >= 4.16 libadwaita >= 1.6 vte291-gtk4 gtksourceview5
Requires:       gvfs gvfs-smb gvfs-fuse hicolor-icon-theme shared-mime-info
Recommends:     gnome-desktop4 poppler-glib

%description
A file browser for GNOME with two panes, tabs, Quick Look, a built-in terminal,
bulk rename, archives, and connections to Samba, Windows, Mac and NAS shares.

%prep
%autosetup

%build

%install
install -d %{buildroot}%{_datadir}/finderbreck
cp -r finderbreck %{buildroot}%{_datadir}/finderbreck/
install -Dm755 data/finderbreck %{buildroot}%{_bindir}/finderbreck
install -Dm644 data/app.finderbreck.FinderBreck.desktop -t %{buildroot}%{_datadir}/applications
install -Dm644 data/app.finderbreck.FinderBreck.metainfo.xml -t %{buildroot}%{_metainfodir}
for size in 48 64 128 256 512; do
  install -Dm644 data/icons/$size/app.finderbreck.FinderBreck.png -t %{buildroot}%{_datadir}/icons/hicolor/${size}x${size}/apps
done
%py_byte_compile %{python3} %{buildroot}%{_datadir}/finderbreck

%check
desktop-file-validate %{buildroot}%{_datadir}/applications/*.desktop
appstream-util validate-relax --nonet %{buildroot}%{_metainfodir}/*.metainfo.xml
HOME=$(mktemp -d) PYTHONPATH=. dbus-run-session -- %{python3} -B -m unittest discover -s tests

%files
%{_bindir}/finderbreck
%{_datadir}/finderbreck/
%{_datadir}/applications/app.finderbreck.FinderBreck.desktop
%{_metainfodir}/app.finderbreck.FinderBreck.metainfo.xml
%{_datadir}/icons/hicolor/*/apps/app.finderbreck.FinderBreck.png

%changelog
* Thu Dec 31 2026 Danny Breckenridge - 0.1.1-1
- Add batch video conversion (MP4, MOV, M4V, WebM, GIF, M4A via ffmpeg)
- Add per-button customizable toolbar colors (Icon Color and Colored Button modes)

* Mon Dec 28 2026 Danny Breckenridge - 0.1.0-1
- First Linux version
