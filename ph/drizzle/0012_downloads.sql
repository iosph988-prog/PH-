CREATE TABLE IF NOT EXISTS `downloads` (
  `id` int NOT NULL AUTO_INCREMENT,
  `title` varchar(160) NOT NULL,
  `url` varchar(2048) NOT NULL,
  `status` enum('draft','published') NOT NULL DEFAULT 'draft',
  `createdBy` int NOT NULL,
  `createdAt` timestamp NOT NULL DEFAULT (now()),
  `updatedAt` timestamp NOT NULL DEFAULT (now()) ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `downloads_status_idx` (`status`),
  KEY `downloads_updated_idx` (`updatedAt`)
);
