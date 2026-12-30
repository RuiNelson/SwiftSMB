# syntax=docker/dockerfile:1
FROM debian:testing

RUN apt-get update && \
    apt-get install -y --no-install-recommends samba && \
    rm -rf /var/lib/apt/lists/*

# Create system users
RUN useradd -M -s /usr/sbin/nologin smbuser && \
    useradd -M -s /usr/sbin/nologin smbadmin && \
    useradd -M -s /usr/sbin/nologin Anna

# Set passwords
RUN echo "smbuser:smbpass123" | chpasswd && \
    echo "smbadmin:smbadmin123" | chpasswd && \
    echo "Anna:1987" | chpasswd

# Configure Samba (must be in place before smbpasswd)
COPY --chmod=644 <<'SMB_CONF' /etc/samba/smb.conf
[global]
    workgroup = WORKGROUP
    server string = SwiftSMB Test Server
    server role = standalone server
    log file = /var/log/samba/log.%m
    max log size = 50
    dns proxy = no
    smb ports = 445
    min protocol = SMB2_02
    map to guest = Bad User
    nt pipe support = yes

[public]
    path = /shares/public
    browseable = yes
    read only = no
    guest ok = yes
    force user = smbuser
    create mask = 0644
    directory mask = 0755

[private]
    path = /shares/private
    browseable = yes
    read only = no
    guest ok = no
    valid users = smbuser, smbadmin
    create mask = 0644
    directory mask = 0755

[readonly]
    path = /shares/readonly
    browseable = yes
    read only = yes
    guest ok = yes

[hidden$]
    path = /shares/hidden
    browseable = no
    read only = no
    valid users = smbadmin
    force user = smbadmin
    create mask = 0644
    directory mask = 0755

[Documents]
    path = /shares/documents
    browseable = yes
    read only = no
    guest ok = no
    valid users = smbuser, smbadmin, Anna
    force user = smbuser
    create mask = 0644
    directory mask = 0755

# Keeps what a Windows server does with each file: its access-control list, named streams, and previous versions. The
# lists are in a user attribute because the container may not write the security ones.
[windows]
    path = /shares/windows
    browseable = yes
    read only = no
    guest ok = no
    valid users = smbuser
    vfs objects = shadow_copy2 acl_xattr streams_xattr
    acl_xattr:ignore system acls = yes
    acl_xattr:security_acl_name = user.NTACL
    shadow:mountpoint = /shares/windows
    shadow:snapdir = /shares/windows-snapshots

# Leaves symbolic links to the client, as a Windows server does
[links]
    path = /shares/links
    browseable = yes
    read only = no
    guest ok = no
    valid users = smbuser
    vfs objects = streams_xattr
    follow symlinks = no
SMB_CONF

# Create Samba users
RUN printf "smbpass123\nsmbpass123\n" | smbpasswd -a smbuser -s && \
    printf "smbadmin123\nsmbadmin123\n" | smbpasswd -a smbadmin -s && \
    printf "1987\n1987\n" | smbpasswd -a Anna -s

# Create share directories
RUN mkdir -p /shares/public && \
    mkdir -p /shares/private && \
    mkdir -p /shares/readonly && \
    mkdir -p /shares/hidden && \
    mkdir -p /shares/documents && \
    mkdir -p /shares/windows /shares/windows-snapshots

# Set ownership and permissions
RUN chown -R smbuser:smbuser /shares/private && \
    chown -R smbuser:smbuser /shares/public && \
    chown -R smbadmin:smbadmin /shares/readonly && \
    chown -R smbuser:smbuser /shares/hidden && \
    chown -R smbuser:smbuser /shares/documents && \
    chown -R smbuser:smbuser /shares/windows && \
    chmod -R 755 /shares && \
    chmod 555 /shares/readonly

# Create test files and directories
RUN mkdir -p /shares/public/testdir/subdir && \
    echo "Hello, SMB!" > /shares/public/testdir/hello.txt && \
    echo "nested content" > /shares/public/testdir/subdir/nested.dat && \
    mkdir -p /shares/public/empty_dir && \
    ln -s /shares/public/testdir/hello.txt /shares/public/testdir/link_to_file && \
    ln -s /shares/public/testdir/subdir /shares/public/testdir/link_to_dir && \
    echo "readme" > /shares/readonly/readme.txt && \
    echo "private file" > /shares/private/secret.txt && \
    awk 'BEGIN{n=5*1024*1024;for(i=0;i<n;i++)printf "%c",i%251}' > /shares/private/largefile.bin && \
    echo "hidden file" > /shares/hidden/hidden.txt && \
    mkdir -p /shares/documents/Anna/Inbox && \
    mkdir -p /shares/documents/shortcuts && \
    mkdir -p /shares/documents/Archive && \
    mkdir -p /shares/documents/Backups && \
    mkdir -p /shares/documents/EmptyFolder && \
    echo "Hello, SMB!" > /shares/documents/greeting.txt && \
    dd if=/dev/zero of=/shares/documents/report.pdf bs=1024 count=2 && \
    echo "draft content" > /shares/documents/draft.txt && \
    echo "log line 1" > /shares/documents/log.txt && \
    echo "app log" > /shares/documents/app.log && \
    printf '\x00\x01\x02\x03' > /shares/documents/data.bin && \
    ln -s /shares/documents/report.pdf /shares/documents/shortcuts/projects && \
    echo "old report" > /shares/documents/Anna/Inbox/old_report.pdf

# Two snapshots of the "windows" share, as directories: the file system of a container has none of its own
RUN cd /shares && \
    for snapshot in "@GMT-2026.01.02-03.04.05" "@GMT-2026.06.07-08.09.10"; do \
        mkdir -p "windows-snapshots/$snapshot/Reports" && \
        printf 'as of %s' "$snapshot" > "windows-snapshots/$snapshot/report.txt" && \
        ln -s report.txt "windows-snapshots/$snapshot/link.txt" && \
        chown -R smbuser:smbuser "windows-snapshots/$snapshot"; \
    done && \
    printf 'deleted since' > "windows-snapshots/@GMT-2026.01.02-03.04.05/Reports/deleted.txt" && \
    mkdir -p windows/Reports windows/Many && \
    printf 'as of now' > windows/report.txt && \
    (cd windows/Many && seq -f 'entry-%05g with a name that takes some room.txt' 12000 | tr '\n' '\0' | xargs -0 touch) && \
    chown -R smbuser:smbuser windows windows-snapshots && \
    mkdir windows/Locked && \
    printf 'secret' > windows/Locked/secret.txt && \
    chmod 700 windows/Locked

# Links that the server follows. The directory of the first one is read-only, so that no test can delete it
RUN mkdir -p /shares/private/followed/tree /shares/private/followed/target /shares/private/followed/loop && \
    cd /shares/private/followed && \
    printf 'keep' > target/keep.txt && \
    ln -s ../target tree/link && \
    ln -s ../loop loop/self && \
    chown -R smbuser:smbuser target loop

# Links that lead inside the "links" share, to one another, and out of it
RUN mkdir -p /shares/links/target/deep && \
    cd /shares/links && \
    printf 'linked' > target/file.txt && \
    printf 'top' > top.txt && \
    ln -s target/file.txt file-link && \
    ln -s target directory-link && \
    ln -s file-link chain-link && \
    ln -s top.txt movable-link && \
    ln -s ../../top.txt target/deep/up-link && \
    ln -s loop-b loop-a && \
    ln -s loop-a loop-b && \
    ln -s ../windows/report.txt outside-link && \
    ln -s /etc/hostname absolute-link && \
    chown -Rh smbuser:smbuser /shares/links

EXPOSE 445

CMD ["smbd", "--foreground", "--no-process-group", "--debuglevel=1"]