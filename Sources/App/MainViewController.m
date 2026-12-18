#import "MainViewController.h"
#import "GeodeAPIClient.h"
#import "IPABuilderService.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

typedef NS_ENUM(NSInteger, PickerMode) {
    PickerModeGDIPA = 1,
    PickerModeGeodeMod = 2,
};

@interface MainViewController () <UIDocumentPickerDelegate>

@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *gdStateLabel;
@property (nonatomic, strong) UILabel *geodeStateLabel;
@property (nonatomic, strong) UILabel *modsStateLabel;
@property (nonatomic, strong) UISwitch *fps120Switch;
@property (nonatomic, strong) UISwitch *safeModeSwitch;
@property (nonatomic, strong) UITextField *offsetField;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) UIButton *buildButton;
@property (nonatomic, strong) UIButton *exportButton;
@property (nonatomic, assign) PickerMode pickerMode;
@property (nonatomic, strong, nullable) GeodeReleaseInfo *latestRelease;

@end

@implementation MainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.06 green:0.07 blue:0.10 alpha:1.0];
    [self buildUI];
    [self refreshStatusLabels];
    [self checkLatestGeodeVersion];
}

- (void)buildUI {
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:scroll];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
    ]];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"Geode ZeroJIT • 120 Гц";
    title.font = [UIFont systemFontOfSize:26 weight:UIFontWeightBold];
    title.textColor = [UIColor whiteColor];
    [stack addArrangedSubview:title];

    UILabel *subtitle = [[UILabel alloc] init];
    subtitle.text = @"Чистый установщик БЕЗ JIT (GD 2.2091 + iOS 27 + LiveContainer)";
    subtitle.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    subtitle.textColor = [UIColor colorWithWhite:0.70 alpha:1.0];
    subtitle.numberOfLines = 0;
    [stack addArrangedSubview:subtitle];

    self.statusLabel = [self makeInfoLabel];
    [stack addArrangedSubview:self.statusLabel];

    self.gdStateLabel = [self makeInfoLabel];
    self.geodeStateLabel = [self makeInfoLabel];
    self.modsStateLabel = [self makeInfoLabel];
    [stack addArrangedSubview:[self makeCardWithViews:@[self.gdStateLabel, self.geodeStateLabel, self.modsStateLabel]]];

    UIButton *btnImportFile = [self makeButton:@"1. Выбрать Geometry Dash 2.2091 (.ipa)" color:[UIColor systemBlueColor] action:@selector(onPickGDIPA)];
    UIButton *btnImportURL = [self makeButton:@"   или скачать GD .ipa по URL" color:[UIColor colorWithRed:0.18 green:0.24 blue:0.35 alpha:1.0] action:@selector(onDownloadGDURL)];
    UIButton *btnDownloadGeode = [self makeButton:@"2. Скачать официальный Geode (api.geode-sdk.org)" color:[UIColor systemIndigoColor] action:@selector(onDownloadGeode)];
    UIButton *btnAddMod = [self makeButton:@"3. Добавить моды (.geode) [необязательно]" color:[UIColor colorWithRed:0.20 green:0.22 blue:0.28 alpha:1.0] action:@selector(onPickMod)];

    [stack addArrangedSubview:btnImportFile];
    [stack addArrangedSubview:btnImportURL];
    [stack addArrangedSubview:btnDownloadGeode];
    [stack addArrangedSubview:btnAddMod];

    self.fps120Switch = [[UISwitch alloc] init];
    self.fps120Switch.on = YES;
    self.safeModeSwitch = [[UISwitch alloc] init];
    self.safeModeSwitch.on = NO;

    self.offsetField = [[UITextField alloc] init];
    self.offsetField.text = @"0xa4c000";
    self.offsetField.textColor = [UIColor whiteColor];
    self.offsetField.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
    self.offsetField.layer.cornerRadius = 6.0;
    self.offsetField.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightMedium];
    self.offsetField.textAlignment = NSTextAlignmentRight;
    self.offsetField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.offsetField.autocorrectionType = UITextAutocorrectionTypeNo;
    [self.offsetField.widthAnchor constraintEqualToConstant:110].active = YES;
    [self.offsetField.heightAnchor constraintEqualToConstant:30].active = YES;

    [stack addArrangedSubview:[self makeCardWithViews:@[
        [self makeToggleRow:@"120 Гц ProMotion (ANGLEGLKit + Triple Buffer)" control:self.fps120Switch],
        [self makeToggleRow:@"Safe Mode (отключить все моды)" control:self.safeModeSwitch],
        [self makeToggleRow:@"Handler Offset (GD 2.2091)" control:self.offsetField],
    ]]];

    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progressView.progress = 0.0f;
    self.progressView.tintColor = [UIColor systemGreenColor];
    [stack addArrangedSubview:self.progressView];

    self.buildButton = [self makeButton:@"4. Собрать 120 Гц IPA (Без JIT)" color:[UIColor systemGreenColor] action:@selector(onBuildIPA)];
    [stack addArrangedSubview:self.buildButton];

    self.exportButton = [self makeButton:@"Открыть / Экспортировать готовый IPA в LiveContainer" color:[UIColor systemOrangeColor] action:@selector(onExportIPA)];
    self.exportButton.hidden = ![[NSFileManager defaultManager] fileExistsAtPath:[IPABuilderService outputIPAPath]];
    [stack addArrangedSubview:self.exportButton];

    self.logView = [[UITextView alloc] init];
    self.logView.backgroundColor = [UIColor colorWithWhite:0.04 alpha:1.0];
    self.logView.textColor = [UIColor colorWithRed:0.65 green:0.95 blue:0.70 alpha:1.0];
    self.logView.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    self.logView.editable = NO;
    self.logView.layer.cornerRadius = 10.0;
    self.logView.text = @"[GeodeZeroJIT] Готов к работе. Режим: 100% JIT-Less.\n";
    [self.logView.heightAnchor constraintEqualToConstant:190].active = YES;
    [stack addArrangedSubview:self.logView];
}

- (UILabel *)makeInfoLabel {
    UILabel *l = [[UILabel alloc] init];
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    l.textColor = [UIColor whiteColor];
    l.numberOfLines = 0;
    return l;
}

- (UIView *)makeCardWithViews:(NSArray<UIView *> *)views {
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor colorWithRed:0.11 green:0.13 blue:0.18 alpha:1.0];
    card.layer.cornerRadius = 12.0;

    UIStackView *inner = [[UIStackView alloc] initWithArrangedSubviews:views];
    inner.axis = UILayoutConstraintAxisVertical;
    inner.spacing = 8.0;
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [inner.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [inner.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
        [inner.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
    ]];
    return card;
}

- (UIView *)makeToggleRow:(NSString *)title control:(UIView *)ctrl {
    UIStackView *row = [[UIStackView alloc] init];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 8.0;

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    lbl.textColor = [UIColor whiteColor];
    lbl.numberOfLines = 2;

    [row addArrangedSubview:lbl];
    [row addArrangedSubview:ctrl];
    return row;
}

- (UIButton *)makeButton:(NSString *)title color:(UIColor *)color action:(SEL)sel {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    btn.titleLabel.numberOfLines = 2;
    btn.backgroundColor = color;
    btn.layer.cornerRadius = 10.0;
    [btn.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)appendLog:(NSString *)line {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.logView.text = [self.logView.text stringByAppendingFormat:@"%@\n", line];
        if (self.logView.text.length > 0) {
            [self.logView scrollRangeToVisible:NSMakeRange(self.logView.text.length - 1, 1)];
        }
    });
}

- (void)refreshStatusLabels {
    BOOL appStoreGD = [IPABuilderService isAppStoreGDInstalled];
    NSInteger maxHz = (NSInteger)UIScreen.mainScreen.maximumFramesPerSecond;
    self.statusLabel.text = [NSString stringWithFormat:@"Экран: %ld Гц | GD из App Store: %@",
                             (long)maxHz,
                             appStoreGD ? @"установлен" : @"не обнаружен в контейнере"];

    self.gdStateLabel.text = [IPABuilderService hasImportedGDIPA]
        ? @"• Geometry Dash IPA: импортирован"
        : @"• Geometry Dash IPA: не выбран (нужен расшифрованный 2.2091 .ipa)";

    NSString *savedVer = [[NSUserDefaults standardUserDefaults] stringForKey:@"GeodeVersion"];
    self.geodeStateLabel.text = [IPABuilderService hasInstalledGeodeDylib]
        ? [NSString stringWithFormat:@"• Geode Loader: установлен (%@)", savedVer ?: @"Geode.ios.dylib"]
        : @"• Geode Loader: не скачан";

    NSArray<NSString *> *mods = [IPABuilderService installedModFileNames];
    self.modsStateLabel.text = [NSString stringWithFormat:@"• Моды (.geode): %lu шт.", (unsigned long)mods.count];
    self.exportButton.hidden = ![[NSFileManager defaultManager] fileExistsAtPath:[IPABuilderService outputIPAPath]];
}

- (void)checkLatestGeodeVersion {
    [GeodeAPIClient fetchLatestReleaseWithCompletion:^(GeodeReleaseInfo *info, NSError *error) {
        if (info) {
            self.latestRelease = info;
            [self appendLog:[NSString stringWithFormat:@"[API] Последний Geode: %@ (GD %@)", info.version, info.gdVersion]];
        } else {
            [self appendLog:[NSString stringWithFormat:@"[API] Ошибка проверки версии: %@", error.localizedDescription]];
        }
    }];
}

- (void)showAlert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Actions

- (void)onPickGDIPA {
    self.pickerMode = PickerModeGDIPA;
    UTType *ipaType = [UTType typeWithFilenameExtension:@"ipa"] ?: UTTypeData;
    UIDocumentPickerViewController *dp = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ipaType, UTTypeData]];
    dp.delegate = self;
    [self presentViewController:dp animated:YES completion:nil];
}

- (void)onPickMod {
    self.pickerMode = PickerModeGeodeMod;
    UTType *modType = [UTType typeWithFilenameExtension:@"geode"] ?: UTTypeData;
    UIDocumentPickerViewController *dp = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[modType, UTTypeData]];
    dp.allowsMultipleSelection = YES;
    dp.delegate = self;
    [self presentViewController:dp animated:YES completion:nil];
}

- (void)onDownloadGDURL {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Скачать GD 2.2091 .ipa"
                                                                message:@"Вставь прямую ссылку на расшифрованный .ipa файл Geometry Dash 2.2091"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"https://.../GeometryDash-2.2091.ipa";
        tf.keyboardType = UIKeyboardTypeURL;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Скачать" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *urlStr = ac.textFields.firstObject.text ?: @"";
        [self appendLog:[NSString stringWithFormat:@"[GD] Скачивание IPA: %@", urlStr]];
        [IPABuilderService downloadGDIPAFromURLString:urlStr progress:^(double f) {
            self.progressView.progress = (float)f;
        } completion:^(BOOL success, NSError *error) {
            [self refreshStatusLabels];
            if (success) {
                [self appendLog:@"[GD] IPA успешно скачан!"];
            } else {
                [self showAlert:@"Ошибка" message:error.localizedDescription];
            }
        }];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)onDownloadGeode {
    void (^startDownload)(GeodeReleaseInfo *) = ^(GeodeReleaseInfo *info) {
        [self appendLog:[NSString stringWithFormat:@"[Geode] Загрузка %@...", info.version]];
        [GeodeAPIClient downloadAndInstallGeode:info
                                     targetDir:[IPABuilderService geodeDir]
                                      progress:^(double f) {
                                          self.progressView.progress = (float)f;
                                      }
                                    completion:^(NSString *dylibPath, NSError *error) {
                                        if (dylibPath) {
                                            [[NSUserDefaults standardUserDefaults] setObject:info.version forKey:@"GeodeVersion"];
                                            [self appendLog:[NSString stringWithFormat:@"[Geode] Установлен %@!", info.version]];
                                            [self refreshStatusLabels];
                                        } else {
                                            [self appendLog:[NSString stringWithFormat:@"[Geode] Ошибка: %@", error.localizedDescription]];
                                            [self showAlert:@"Ошибка загрузки Geode" message:error.localizedDescription];
                                        }
                                    }];
    };

    if (self.latestRelease) {
        startDownload(self.latestRelease);
    } else {
        [GeodeAPIClient fetchLatestReleaseWithCompletion:^(GeodeReleaseInfo *info, NSError *error) {
            if (info) {
                self.latestRelease = info;
                startDownload(info);
            } else {
                [self showAlert:@"Ошибка API Geode" message:error.localizedDescription];
            }
        }];
    }
}

- (void)onBuildIPA {
    [self.view endEditing:YES];
    NSString *offsetStr = [self.offsetField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    uint64_t handlerOffset = strtoull(offsetStr.UTF8String, NULL, 16);
    if (handlerOffset == 0) {
        handlerOffset = 0xa4c000;
    }

    self.buildButton.enabled = NO;
    self.progressView.progress = 0.0f;

    [IPABuilderService buildPatchedIPAWithHandlerOffset:handlerOffset
                                            enable120Hz:self.fps120Switch.isOn
                                               safeMode:self.safeModeSwitch.isOn
                                               progress:^(double f, NSString *stage) {
                                                   self.progressView.progress = (float)f;
                                               }
                                                    log:^(NSString *line) {
                                                        [self appendLog:line];
                                                    }
                                             completion:^(NSString *outputPath, NSError *error) {
                                                 self.buildButton.enabled = YES;
                                                 [self refreshStatusLabels];
                                                 if (outputPath) {
                                                     [self onExportIPA];
                                                 } else {
                                                     [self appendLog:[NSString stringWithFormat:@"[Ошибка] %@", error.localizedDescription]];
                                                     [self showAlert:@"Ошибка сборки" message:error.localizedDescription];
                                                 }
                                             }];
}

- (void)onExportIPA {
    NSString *outPath = [IPABuilderService outputIPAPath];
    if (![[NSFileManager defaultManager] fileExistsAtPath:outPath]) {
        [self showAlert:@"Файл не найден" message:@"Сначала нажми «Собрать 120 Гц IPA»."];
        return;
    }
    NSURL *url = [NSURL fileURLWithPath:outPath];
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    vc.popoverPresentationController.sourceView = self.exportButton;
    vc.popoverPresentationController.sourceRect = self.exportButton.bounds;
    [self presentViewController:vc animated:YES completion:nil];
}

#pragma mark - UIDocumentPickerDelegate

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) return;
    NSError *err = nil;
    if (self.pickerMode == PickerModeGDIPA) {
        if ([IPABuilderService importGDIPAFromURL:urls.firstObject error:&err]) {
            [self appendLog:[NSString stringWithFormat:@"[GD] Импортирован: %@", urls.firstObject.lastPathComponent]];
        } else {
            [self showAlert:@"Ошибка импорта" message:err.localizedDescription];
        }
    } else if (self.pickerMode == PickerModeGeodeMod) {
        for (NSURL *u in urls) {
            if ([IPABuilderService importGeodeModFromURL:u error:&err]) {
                [self appendLog:[NSString stringWithFormat:@"[Мод] Добавлен: %@", u.lastPathComponent]];
            }
        }
    }
    [self refreshStatusLabels];
}

@end
